import Foundation
import SystemConfiguration

@MainActor
struct BareumInput {
    private var held = false
    private var consumed = false
    static let feature = "caps-lock-input-switch"

    static func consoleSession() -> Bool {
        var uid: uid_t = 0
        let user = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) as String?
        return uid == getuid() && user.map { !$0.isEmpty && $0 != "loginwindow" } == true
    }

    static func payload(root: Bool = getuid() == 0, console: @MainActor () -> Bool = { consoleSession() },
                        supported: @MainActor () -> Bool = { InputSourceSwitcher.canSwitch }) -> [String: Any] {
        ["product": "remote-host", "version": "1.3.1", "features": !root && console() && supported() ? [feature] : []] // Bareum
    }

    mutating func handle(_ code: String, down: Bool, repeatKey: Bool, root: Bool = getuid() == 0,
                         change: @MainActor () -> Bool = { InputSourceSwitcher.capsLockPressed() }) -> Bool {
        guard code == "CapsLock" else { return false }
        if root { return true }
        if !down {
            defer { self = Self() }
            return consumed
        }
        if !held && !repeatKey {
            held = true
            consumed = change()
        }
        return consumed
    }
}
