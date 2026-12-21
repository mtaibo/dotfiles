// NoiseToggle: the F5 (dictation) key switches the connected AirPods between
// Noise Cancellation and Transparency.
//
// There's no public API for the listening mode, and IOBluetoothDevice's
// private setListeningMode: only changes a cached value on macOS 27 without
// reaching the AirPods. So this does what a person would: opens the Sound menu
// extra, presses the other mode and closes it again (~0.3 s), through the
// Accessibility API.
//
// The dictation key sends a consumer-page usage that hotkeys can't catch, so
// it's remapped with hidutil to F18, which the built-in keyboard doesn't have.
import Carbon.HIToolbox
import Cocoa

// Names the Sound menu gives the modes, per system language.
let noiseCancellation: Set = ["Noise Cancellation", "Cancelación de ruido"]
let transparency: Set = ["Transparency", "Transparencia"]

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    AXUIElementCopyAttributeValue(e, name as CFString, &value)
    return value
}

func find(_ e: AXUIElement, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(e) { return e }
    for child in (attr(e, "AXChildren") as? [AXUIElement]) ?? [] {
        if let found = find(child, match) { return found }
    }
    return nil
}

func press(_ e: AXUIElement) { AXUIElementPerformAction(e, kAXPressAction as CFString) }

func appElement(_ bundleId: String) -> AXUIElement? {
    NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleId }
        .map { AXUIElementCreateApplication($0.processIdentifier) }
}

// Waits up to a second for the open Sound menu to show something.
func waitFor(_ match: @escaping (AXUIElement) -> Bool) -> AXUIElement? {
    for _ in 0..<40 {
        if let cc = appElement("com.apple.controlcenter") {
            for window in (attr(cc, "AXWindows") as? [AXUIElement]) ?? [] {
                if let found = find(window, match) { return found }
            }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.025))
    }
    return nil
}

func isAirPods(_ e: AXUIElement) -> Bool {
    (attr(e, "AXIdentifier") as? String ?? "").hasPrefix("sound-device-")
}

func modeToggle(_ names: Set<String>) -> (AXUIElement) -> Bool {
    { e in
        attr(e, "AXRole") as? String == "AXCheckBox" && isAirPods(e)
            && names.contains(attr(e, "AXDescription") as? String ?? "")
    }
}

func toggle() {
    guard AXIsProcessTrusted(),
        let bar = appElement("com.apple.MenuBarAgent").flatMap({ attr($0, "AXExtrasMenuBar") }),
        let sound = find(bar as! AXUIElement, {
            attr($0, "AXIdentifier") as? String == "com.apple.menuextra.sound"
        })
    else {
        NSSound.beep()
        return
    }

    press(sound)
    defer { press(sound) }

    var nc = waitFor(modeToggle(noiseCancellation))
    if nc == nil,
        let triangle = waitFor({
            attr($0, "AXRole") as? String == "AXDisclosureTriangle" && isAirPods($0)
                && (attr($0, "AXValue") as? Int) == 0
        })
    {
        // The AirPods' row is collapsed: expand it to show the modes.
        press(triangle)
        nc = waitFor(modeToggle(noiseCancellation))
    }
    guard let nc, let tr = waitFor(modeToggle(transparency)) else {
        NSSound.beep()  // no AirPods with listening modes connected
        return
    }

    press((attr(nc, "AXValue") as? Int) == 1 ? tr : nc)
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
}

// Dictation (consumer page 0x0C, usage 0xCF) -> F18 (keyboard page, 0x6D).
// Lost on reboot, so it's set every time the agent starts, and after waking.
@objc final class Remap: NSObject {
    @objc func apply() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        task.arguments = [
            "property", "--set",
            #"{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":0xC000000CF,"HIDKeyboardModifierMappingDst":0x70000006D}]}"#,
        ]
        task.standardOutput = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }
}

let remap = Remap()
remap.apply()
NSWorkspace.shared.notificationCenter.addObserver(
    remap, selector: #selector(Remap.apply), name: NSWorkspace.didWakeNotification, object: nil)

// Asks for Accessibility once; without it the Sound menu can't be driven.
let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
_ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)

var busy = false
var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
    DispatchQueue.main.async {
        guard !busy else { return }
        busy = true
        toggle()
        busy = false
    }
    return noErr
}, 1, &spec, nil, nil)

var ref: EventHotKeyRef?
RegisterEventHotKey(
    UInt32(kVK_F18), 0, EventHotKeyID(signature: OSType(0x4E54_4F47), id: 1),  // 'NTOG'
    GetApplicationEventTarget(), 0, &ref)

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
