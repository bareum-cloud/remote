import AppKit
import Darwin
import Foundation

struct BareumOriginalPresence: Codable, Equatable {
    enum State: Codable, Equatable { case present, absent, unknown }

    private static let bundleIdentifier = "com.reddawn.tailremote"
    private static let socket = "/var/run/tailremote/input.sock"
    static let servePort = 7443
    private static let targetPort = 17581

    var app: State = .unknown
    var daemon: State = .unknown
    var serve: State = .unknown

    enum Failure: String, Codable {
        case notChecked, daemonPathUnexpected, daemonLookupFailed
        case tailscaleUnavailable, serveQueryFailed, serveResponseInvalid, hostQueryFailed

        func message(korean: Bool) -> String {
            let text: (String, String)
            switch self {
            case .notChecked: text = ("첫 조회 대기", "Initial check pending")
            case .daemonPathUnexpected: text = ("데몬 경로가 소켓이 아닙니다", "Daemon path is not a socket")
            case .daemonLookupFailed: text = ("데몬 소켓 조회 실패", "Daemon socket query failed")
            case .tailscaleUnavailable: text = ("Tailscale 명령 확인 실패", "Tailscale executable unavailable")
            case .serveQueryFailed: text = ("Serve 조회 실패", "Serve query failed")
            case .serveResponseInvalid: text = ("Serve 응답 해석 실패", "Could not interpret Serve response")
            case .hostQueryFailed: text = ("실행 중인 앱의 상태 조회 실패", "Could not read status from the running host")
            }
            return korean ? text.0 : text.1
        }
    }

    var daemonFailure: Failure?
    var serveFailure: Failure?

    var hasPresence: Bool { [app, daemon, serve].contains(.present) }
    var hasUnknown: Bool { [app, daemon, serve].contains(.unknown) }

    @MainActor
    static func appState() -> State {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .contains(where: { !$0.isTerminated }) ? .present : .absent
    }

    static func read(app: State) -> Self {
        let (daemon, daemonFailure) = readSocket(at: socket)
        let (serve, serveFailure) = readServe()
        return Self(app: app, daemon: daemon, serve: serve, daemonFailure: daemonFailure, serveFailure: serveFailure)
    }

    static func socketState(at path: String) -> State {
        readSocket(at: path).0
    }

    private static func readSocket(at path: String) -> (State, Failure?) {
        var info = stat()
        if lstat(path, &info) == 0 {
            return (info.st_mode & S_IFMT) == S_IFSOCK ? (.present, nil) : (.unknown, .daemonPathUnexpected)
        }
        return errno == ENOENT ? (.absent, nil) : (.unknown, .daemonLookupFailed)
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

    private static func readServe() -> (State, Failure?) {
        guard let executable = TSAccess.defaultCandidatePaths.first(where: {
            FileManager.default.isExecutableFile(atPath: $0) && TSAccess.isTrustedExecutable(at: $0)
        }) else { return (.unknown, .tailscaleUnavailable) }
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
            let deadline = DispatchWorkItem {
                // 이 조회에서 만든 프로세스만 종료한다.
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3, execute: deadline)
            defer { deadline.cancel() }
            let data = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return (.unknown, .serveQueryFailed) }
            let state = serveState(from: data)
            return (state, state == .unknown ? .serveResponseInvalid : nil)
        } catch {
            return (.unknown, .serveQueryFailed)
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
        if !present.isEmpty { lines.append(korean ? "원본 실행 항목이 있습니다. \(present)" : "Original running: \(present).") }
        if !unknown.isEmpty { lines.append(korean ? "확인하지 못함: \(unknown)" : "Could not verify: \(unknown).") }
        if hasUnknown {
            let reasons = [daemonFailure, serveFailure].compactMap { $0 }
            lines.append((reasons.isEmpty ? [Failure.notChecked] : reasons)
                .map { $0.message(korean: korean) }.joined(separator: ", "))
        }
        lines.append(korean ? "원본은 이 앱의 접속 코드를 묻지 않습니다." : "The original does not ask for this app’s access code.")
        return lines.joined(separator: "\n")
    }
}
