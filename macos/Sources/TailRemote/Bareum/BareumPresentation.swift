import AppKit
import Foundation

extension BareumIdentity {
    static var commandHelp: String {
        let usage = """
        \(productName) - Remote desktop host

        Usage:
          \(commandName)                          Open the desktop window
          \(commandName) start [--headless]       Launch the host in the background
          \(commandName) stop                     Stop the running host
          \(commandName) status                   Show host status, displays, and online peers
          \(commandName) url                      Print this host's HTTPS URL when available
          \(commandName) update                   Check for updates when available
          \(commandName) display add --width W --height H [--hidpi]
          \(commandName) display remove           Remove the virtual display
          \(commandName) direct on [--port N]     Enable the LAN listener
          \(commandName) direct off               Disable the LAN listener
          \(commandName) direct rotate-token      Generate a new LAN access code
          \(commandName) wake <peer|mac>           Send a Wake-on-LAN packet
          \(commandName) --help                   Show this help message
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
