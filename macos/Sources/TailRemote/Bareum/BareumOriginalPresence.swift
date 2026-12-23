import AppKit
import Darwin
import Foundation

struct BareumOriginalPresence: Equatable {
    enum State: Equatable { case present, absent, unknown }

    private static let bundleIdentifier = "com.reddawn.tailremote"
    private static let socket = "/var/run/tailremote/input.sock"
    private static let servePort = 7443
    private static let targetPort = 17581

    var app: State = .unknown
    var daemon: State = .unknown
    var serve: State = .unknown

    @MainActor
    static func read() async -> Self {
        let app: State = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .contains(where: { !$0.isTerminated }) ? .present : .absent
        return await Task.detached(priority: .utility) {
            Self(app: app, daemon: socketState(at: socket), serve: readServe())
        }.value
    }

    static func socketState(at path: String) -> State {
        var info = stat()
        if lstat(path, &info) == 0 {
            return (info.st_mode & S_IFMT) == S_IFSOCK ? .present : .unknown
        }
        return errno == ENOENT ? .absent : .unknown
    }

    static func serveState(from data: Data) -> State {
        guard let config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .unknown
        }
        return serveState(in: config)
    }

    private static func serveState(in config: [String: Any]) -> State {
        let web = config["Web"] as? [String: Any]
        let tcp = config["TCP"] as? [String: Any]
        let foreground = config["Foreground"] as? [String: Any]
        var uncertain = (config["Web"] != nil && web == nil)
            || (config["TCP"] != nil && tcp == nil)
            || (config["Foreground"] != nil && foreground == nil)
            || !Set(config.keys).subtracting(["TCP", "Web", "AllowFunnel", "Foreground", "Services", "ETag"]).isEmpty

        for (authority, entry) in web ?? [:] where authority.hasSuffix(":\(servePort)") {
            guard let handlers = (entry as? [String: Any])?["Handlers"] as? [String: Any] else {
                uncertain = true
                continue
            }
            for raw in handlers.values {
                guard let handler = raw as? [String: Any] else { uncertain = true; continue }
                guard let proxy = handler["Proxy"] else { continue }
                guard let target = proxy as? String, let url = URLComponents(string: target), let host = url.host else {
                    uncertain = true
                    continue
                }
                if isOriginalTarget(host: host, port: url.port) { return .present }
            }
        }
        if let value = tcp?[String(servePort)] {
            if let entry = value as? [String: Any] {
                if let destination = entry["TCPForward"] {
                    if let target = destination as? String, let url = URLComponents(string: "tcp://" + target),
                       let host = url.host {
                        if isOriginalTarget(host: host, port: url.port) { return .present }
                    } else {
                        uncertain = true
                    }
                }
            } else {
                uncertain = true
            }
        }
        for raw in foreground?.values ?? [:].values {
            guard let entry = raw as? [String: Any] else { uncertain = true; continue }
            switch serveState(in: entry) {
            case .present: return .present
            case .unknown: uncertain = true
            case .absent: break
            }
        }
        return uncertain ? .unknown : .absent
    }

    private static func isOriginalTarget(host: String, port: Int?) -> Bool {
        port == targetPort && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }

    private static func readServe() -> State {
        guard let executable = try? TSAccess.cachedExecutable() else { return .unknown }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["serve", "status", "--json"]
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "dumb"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: deadline)
            defer { deadline.cancel() }
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? serveState(from: data) : .unknown
        } catch {
            return .unknown
        }
    }

    func message(korean: Bool) -> String? {
        let items = [(app, korean ? "원본 앱" : "original app"),
                     (daemon, korean ? "데몬 소켓" : "daemon socket"),
                     (serve, korean ? "Serve 항목" : "Serve route")]
        let present = items.filter { $0.0 == .present }.map(\.1).joined(separator: ", ")
        let unknown = items.filter { $0.0 == .unknown }.map(\.1).joined(separator: ", ")
        guard !present.isEmpty || !unknown.isEmpty else { return nil }
        var lines = [String]()
        if !present.isEmpty { lines.append(korean ? "원본이 아직 실행 중입니다. \(present)" : "Original still active: \(present).") }
        if !unknown.isEmpty { lines.append(korean ? "확인하지 못함: \(unknown)" : "Could not verify: \(unknown).") }
        lines.append(korean ? "원본은 이 앱의 접속 코드를 묻지 않습니다." : "The original does not ask for this app’s access code.")
        return lines.joined(separator: "\n")
    }
}
