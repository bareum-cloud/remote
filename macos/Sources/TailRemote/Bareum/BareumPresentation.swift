import AppKit
import Foundation

extension BareumIdentity {
    static var commandHelp: String {
        let usage = """
        \(productName) - Remote desktop over Tailscale

        Usage:
          \(commandName)                         Open the \(productName) desktop window
          \(commandName) start [--headless]      Launch host in background and wait until ready
          \(commandName) stop                    Stop the running \(productName) host
          \(commandName) status                  Show host status, URL, displays, and online peers
          \(commandName) url                     Print this device's HTTPS remote desktop URL
          \(commandName) update                  Check for updates and install if available
          \(commandName) display add --width W --height H [--hidpi]
                                                Create a virtual display
          \(commandName) display remove          Remove the virtual display
          \(commandName) direct on [--port N]    Enable Direct Network (LAN / VPN) listener
          \(commandName) direct off              Disable Direct Network listener
          \(commandName) direct rotate-token     Generate a new Direct Network access token
          \(commandName) wake <peer|mac>         Send Wake-on-LAN packet to an offline peer or MAC
          \(commandName) --help                  Show this help message
        """
        guard let helpURL else { return usage }
        return usage + "\n\nTroubleshooting & agent guide: \(helpURL.absoluteString)"
    }

    @MainActor
    static var openTroubleshooting: (() -> Void)? {
        guard let helpURL else { return nil }
        return { NSWorkspace.shared.open(helpURL) }
    }

    static func locateApp() -> URL? {
        let executableBundle = InstalledAppBundle.resolve(executableURL: InstalledAppBundle.currentProcessExecutableURL())?.bundleURL
        let homeApp = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/" + bundleName)
        let systemApp = URL(fileURLWithPath: "/Applications", isDirectory: true).appendingPathComponent(bundleName)
        return [executableBundle, Bundle.main.bundleURL, homeApp, systemApp]
            .compactMap { $0 }.first(where: matchesApp)
    }
}

@MainActor
extension BareumIdentity {
    static var runningApp: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: BareumIdentity.bundleIdentifier)
            .first { !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }
}
