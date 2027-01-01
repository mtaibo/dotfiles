// CRC: shows one notification and leaves. `crc watch` (tools/crc/crc.py) runs it
// as `CRC <title> <text> [sound]`; being an app gives it an icon of its own.
import Cocoa
import UserNotifications

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("usage: CRC <title> <text> [sound]")
    exit(2)
}

func leave(_ problem: String?) -> Never {
    if let problem { FileHandle.standardError.write(Data("CRC: \(problem)\n".utf8)) }
    exit(problem == nil ? 0 : 1)
}

let center = UNUserNotificationCenter.current()
// The first time, this waits for the answer to macOS's question.
center.requestAuthorization(options: [.alert, .sound]) { granted, error in
    guard granted else { leave(error?.localizedDescription ?? "notifications are off in System Settings") }
    let content = UNMutableNotificationContent()
    content.title = args[1]
    content.body = args[2]
    if args.count > 3 { content.sound = .default }
    // Always the same one: only the latest state counts.
    center.removeDeliveredNotifications(withIdentifiers: ["lid"])
    center.add(UNNotificationRequest(identifier: "lid", content: content, trigger: nil)) { error in
        // Time for macOS to take it before the app is gone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { leave(error?.localizedDescription) }
    }
}
// Nobody answered: another one will ask again.
DispatchQueue.main.asyncAfter(deadline: .now() + 300) { leave("no answer to the permission question") }

NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
