// ScreenOff: ⌃⌥⌘B blacks out every display and swallows all keyboard,
// trackpad and mouse input, to clean the Mac or use it as a mirror. Only
// Touch ID brings it back: a registered finger on the sensor, or a press of
// the button.
import Carbon.HIToolbox
import Cocoa
import IOKit.pwr_mgt
import LocalAuthentication

// The built-in panel's backlight, through the private DisplayServices
// framework: a black overlay alone would leave the LCD glowing.
enum Backlight {
    typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let lib = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getFn = lib.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: Get.self) }
    private static let setFn = lib.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: Set.self) }

    static var builtIn: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static func get() -> Float? {
        guard let id = builtIn, let getFn else { return nil }
        var value: Float = 0
        return getFn(id, &value) == 0 ? value : nil
    }

    static func set(_ value: Float) {
        guard let id = builtIn, let setFn else { return }
        _ = setFn(id, value)
    }
}

final class ScreenOff: NSObject {
    private(set) var isOff = false
    fileprivate var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var windows: [NSWindow] = []
    private var savedBrightness: Float?
    private var keepDark: Timer?
    private var safety: Timer?
    private var sleepAssertion: IOPMAssertionID = 0
    private var auth: LAContext?

    // Gives up on its own after this long, in case Touch ID can't be used.
    private let maxDuration: TimeInterval = 30 * 60

    func start() {
        // Asks for Accessibility once; without it the input can't be blocked.
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)

        registerHotKey()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(turnOn), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(turnOn), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(turnOn), name: .init("com.apple.screenIsLocked"), object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { screenOff.requestOff() }
            return noErr
        }, 1, &spec, nil, nil)

        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5343_4F46), id: 1)  // 'SCOF'
        RegisterEventHotKey(
            UInt32(kVK_ANSI_B), UInt32(controlKey | optionKey | cmdKey), id,
            GetApplicationEventTarget(), 0, &ref)
    }

    // Waits for the shortcut's modifiers to be released: swallowing their
    // key-ups would leave apps thinking ⌘ is still held afterwards.
    func requestOff() {
        guard !isOff else { return }
        let held: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        if !CGEventSource.flagsState(.hidSystemState).intersection(held).isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.requestOff() }
            return
        }
        turnOff()
    }

    private func turnOff() {
        guard AXIsProcessTrusted(), startBlockingInput() else {
            NSSound.beep()
            return
        }
        isOff = true

        showOverlays()
        blackOutGamma()
        savedBrightness = Backlight.get()
        Backlight.set(0)
        // Auto-brightness would turn the backlight back up.
        keepDark = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in Backlight.set(0) }

        IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "ScreenOff" as CFString, &sleepAssertion)
        safety = Timer.scheduledTimer(withTimeInterval: maxDuration, repeats: false) { _ in self.turnOn() }

        waitForTouchID()
    }

    @objc func turnOn() {
        guard isOff else { return }
        isOff = false

        auth?.invalidate()
        auth = nil
        keepDark?.invalidate()
        safety?.invalidate()
        if sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
        stopBlockingInput()
        CGDisplayRestoreColorSyncSettings()
        if let savedBrightness { Backlight.set(savedBrightness) }
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    // MARK: Touch ID

    private func waitForTouchID() {
        guard isOff else { return }
        let context = LAContext()
        context.localizedFallbackTitle = ""
        auth = context

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            // Locked out after too many misses (a cloth on the sensor, say):
            // the button still works, since pressing it locks the Mac.
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "turn the screen back on") {
            ok, _ in
            DispatchQueue.main.async {
                guard self.auth === context else { return }
                if ok {
                    self.turnOn()
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.waitForTouchID() }
                }
            }
        }
    }

    // MARK: Input

    private func startBlockingInput() -> Bool {
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask.max, callback: swallow, userInfo: nil)
        else { return false }
        self.tap = tap
        tapSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func stopBlockingInput() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }

    // MARK: Displays

    private func showOverlays() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { screen in
            let window = NSWindow(
                contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            window.backgroundColor = .black
            window.isOpaque = true
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            return window
        }
    }

    // Also darkens external monitors, whose backlight can't be reached.
    private func blackOutGamma() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        for id in ids.prefix(Int(count)) {
            CGSetDisplayTransferByFormula(id, 0, 0, 1, 0, 0, 1, 0, 0, 1)
        }
    }

    @objc private func screensChanged() {
        guard isOff else { return }
        showOverlays()
        blackOutGamma()
    }
}

// The power key (the Touch ID button) arrives as a system-defined event.
private func isPowerKey(_ event: CGEvent) -> Bool {
    guard event.type.rawValue == UInt32(NX_SYSDEFINED), let ns = NSEvent(cgEvent: event) else { return false }
    let key = (ns.data1 & 0xFFFF_0000) >> 16
    return ns.subtype.rawValue == Int16(NX_SUBTYPE_POWER_KEY)
        || (ns.subtype.rawValue == 8 && key == Int(NX_POWER_KEY))
}

private func swallow(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = screenOff.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        return nil
    }
    guard screenOff.isOff else { return Unmanaged.passUnretained(event) }
    if isPowerKey(event) {
        DispatchQueue.main.async { screenOff.turnOn() }
    }
    return nil
}

let screenOff = ScreenOff()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
screenOff.start()
app.run()
