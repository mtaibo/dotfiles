// MiddleClick: a three-finger tap in Firefox is a middle click, so tabs close
// on the trackpad like they do with a mouse wheel.
//
// Apps only get clicks already made up, never the fingers, so this reads them
// from the private MultitouchSupport framework. It looks for a quick tap that
// doesn't move because three-finger drag is on: moving three fingers is macOS's.
import Cocoa

let firefox = "org.mozilla.firefox"
let longestTap = 0.3 // seconds
let farthestMove: Float = 0.03 // of the trackpad's side

// The start of each finger in a frame: its place on the trackpad, 0 to 1, is at
// byte 32 and the next finger starts 96 bytes later.
let fingerSize = 96
let positionOffset = 32

typealias FrameCallback = @convention(c) (
    UnsafeRawPointer?, UnsafeRawPointer?, Int32, Double, Int32
) -> Int32

let framework = dlopen(
    "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)

func load<T>(_ name: String, as type: T.Type) -> T {
    guard let symbol = dlsym(framework, name) else { fatalError("no \(name)") }
    return unsafeBitCast(symbol, to: type)
}

let createDevices = load("MTDeviceCreateList", as: (@convention(c) () -> Unmanaged<CFArray>).self)
let register = load(
    "MTRegisterContactFrameCallback",
    as: (@convention(c) (UnsafeRawPointer, FrameCallback) -> Void).self)
let start = load("MTDeviceStart", as: (@convention(c) (UnsafeRawPointer, Int32) -> Void).self)

// The touch in progress, from the first finger down to the last one up.
var began: Double?
var mostFingers: Int32 = 0
var origin: SIMD2<Float>?
var moved = false

func middleClick() {
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == firefox,
        let place = CGEvent(source: nil)?.location
    else { return }
    for type in [CGEventType.otherMouseDown, .otherMouseUp] {
        CGEvent(
            mouseEventSource: nil, mouseType: type, mouseCursorPosition: place, mouseButton: .center
        )?.post(tap: .cghidEventTap)
    }
}

let onFrame: FrameCallback = { _, fingers, count, time, _ in
    if count == 0 {
        if let began, mostFingers == 3, !moved, time - began < longestTap {
            DispatchQueue.main.async(execute: middleClick)
        }
        began = nil
        mostFingers = 0
        origin = nil
        moved = false
        return 0
    }
    if began == nil { began = time }
    mostFingers = max(mostFingers, count)
    if count == 3, let fingers {
        var centre = SIMD2<Float>()
        for i in 0..<3 {
            let at = i * fingerSize + positionOffset
            centre.x += fingers.loadUnaligned(fromByteOffset: at, as: Float.self) / 3
            centre.y += fingers.loadUnaligned(fromByteOffset: at + 4, as: Float.self) / 3
        }
        if let origin {
            let d = centre - origin
            if (d * d).sum().squareRoot() > farthestMove { moved = true }
        } else {
            origin = centre
        }
    }
    return 0
}

// Asks once for Accessibility, which posting clicks needs.
if !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }

let devices = createDevices().takeRetainedValue()
for i in 0..<CFArrayGetCount(devices) {
    guard let device = CFArrayGetValueAtIndex(devices, i) else { continue }
    register(device, onFrame)
    start(device, 0)
}

// The trackpad stops reporting after sleep: launchd starts this again.
NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
) { _ in exit(0) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.run()
