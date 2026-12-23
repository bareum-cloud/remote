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
          \(commandName) direct rotate-token      Replace the access code and disconnect remote sessions
          \(commandName) unpublish                Remove this app's Serve route after quitting
          \(commandName) login-off                Turn off this app's Launch at Login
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
    static var runningApp: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: BareumIdentity.bundleIdentifier)
            .first { !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }

    static func run(
        _ command: BareumCLICommand,
        args: [String],
        isRunning: () -> Bool,
        request: () -> Data?,
        startupError: () -> String?,
        read: () -> BareumStatus,
        launch: () throws -> Int32,
        launchWait: Duration = .seconds(3),
        emit: (String) -> Void
    ) -> Int32? {
        let policy = BareumStatus()
        if command == .update, let reason = policy.updatesDisabledText(korean: false) {
            emit(reason)
            return 1
        }

        let surface: BareumStatus.Surface
        switch command {
        case .help, .longHelp, .shortHelp: surface = .help
        case .start: surface = .start
        case .status: surface = .status
        case .url: surface = .url
        case .direct where args.first.flatMap(BareumCLICommand.Direct.init(rawValue:)) != nil: surface = .directOn
        default: return nil
        }


        var running = isRunning()
        let launching = surface == .start && !running
        if launching, (try? launch()) != 0 {
            var status = read()
            status.startupError = "Could not launch \(BareumIdentity.productName)."
            if let text = status.blockedText(surface, korean: false) { emit(text) }
            return 1
        }

        let deadline = ContinuousClock.now + launchWait
        var reply: BareumStatus?
        var failure: String?
        repeat {
            running = running || isRunning()
            if running {
                if let data = request(),
                   let status = try? JSONDecoder().decode(BareumStatus.self, from: data) {
                    reply = status
                    if status.server != .starting { break }
                }
                if let error = startupError() {
                    failure = error
                    break
                }
            }
            guard launching && ContinuousClock.now < deadline else { break }
            Thread.sleep(forTimeInterval: 0.1)
        } while true

        var status = reply ?? (running || launching ? BareumStatus(server: .unreachable) : read())

        if let failure {
            status.server = .failed
            status.startupError = failure
        } else if reply == nil && status.server == .unreachable && surface != .start && surface != .status {
            status.original.serveFailure = .hostQueryFailed
        }
        if surface == .help { emit(BareumIdentity.commandHelp) }
        if let text = status.blockedText(surface, korean: false) { emit(text) }

        if surface == .directOn && (args.first != "on" || !running || !status.remoteBlocked) { return nil }
        if surface == .url && !status.remoteBlocked { return nil }
        switch surface {
        case .start, .status:
            emit(status.serverDescription)
            return status.server == .listening ? 0 : 1
        case .help:
            return 0
        default:
            return 1
        }
    }
}
