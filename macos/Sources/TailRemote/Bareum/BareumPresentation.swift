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
          \(commandName) status                   Show host and original app status
          \(commandName) url                      Show whether a remote URL is available
          \(commandName) update                   Show whether updates are available
          \(commandName) display add --width W --height H [--hidpi]
          \(commandName) display remove           Remove the virtual display
          \(commandName) direct on [--port N]     Request LAN access
          \(commandName) direct off               Disable the LAN listener
          \(commandName) direct rotate-token      Generate a new LAN access code
          \(commandName) wake <peer|mac>           Send a Wake-on-LAN packet
          \(commandName) --help                   Show this help message
        """
        let instructions = """

        To stop the original, quit it from its own menu and turn off Launch at Login there.
        Turn off Remote Unlock in the original app to unregister its daemon.
        If only the original route uses its Serve port, turn off that HTTPS listener:
          tailscale serve --https=\(BareumOriginalPresence.servePort) off
        """
        let usageWithInstructions = usage + "\n" + instructions
        guard let helpURL else { return usageWithInstructions }
        return usageWithInstructions + "\n\nTroubleshooting & agent guide: \(helpURL.absoluteString)"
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
enum BareumStatusCommand {
    static func run(
        _ command: String,
        args: [String],
        isRunning: () -> Bool = {
            NSRunningApplication.runningApplications(withBundleIdentifier: BareumIdentity.bundleIdentifier)
                .contains { !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        },
        request: () -> Data?,
        read: (() -> BareumStatus)? = nil,
        launch: () throws -> Int32,
        emit: (String) -> Void = { print($0) }
    ) -> Int32? {
        let policy = BareumStatus()
        if command == "update", let reason = policy.updatesDisabledText(korean: false) {
            emit(reason)
            return 1
        }

        let surface: BareumStatus.Surface
        switch command {
        case "help", "--help", "-h": surface = .help
        case "start": surface = .start
        case "status": surface = .status
        case "url": surface = .url
        case "direct" where args.first == "on": surface = .directOn
        default: return nil
        }
        guard policy.remoteBlocked else { return nil }
        let running = isRunning()
        let status = BareumStatus.readForCommand(running: running, request: request, read: read)
        if surface == .help { emit(BareumIdentity.commandHelp) }
        if let text = status.blockedText(surface, korean: false) { emit(text) }

        switch surface {
        case .start where !running:
            guard (try? launch()) == 0 else {
                emit("Could not launch \(BareumIdentity.productName).")
                return 1
            }
            emit("Host launch requested.")
            return 0
        case .start, .status:
            emit(running ? "Host process is running." : "Host process is stopped.")
            return running ? 0 : 1
        case .help:
            return 0
        default:
            return 1
        }
    }
}
