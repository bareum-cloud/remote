import Foundation
import ServiceManagement

struct BareumCLI {
    static var isRoot: Bool { getuid() == 0 || geteuid() == 0 }
    static let rootError = "Cannot use the local host key as root. Run as the user who started Bareum Remote."

    var root = Self.isRoot
    var loginStatus: () -> SMAppService.Status = { SMAppService.mainApp.status }
    var unregister: () throws -> Void = { try SMAppService.mainApp.unregister() }

    func loginOff(emit: (String) -> Void) -> Int32 {
        BareumLoginItem.turnOff(status: loginStatus, unregister: unregister, emit: emit)
    }

    func statusExtras(_ original: BareumOriginalPresence, code: String?, login: Bool?) -> [String] {
        let state = loginStatus()
        let registration = state == .requiresApproval ? "Launch at Login: requires approval"
            : BareumLoginItem.description(login ?? (state == .enabled))
        return [original.message(korean: false), code.map { "Access code: " + $0 }, registration].compactMap { $0 }
    }

    // 로컬 열쇠를 다른 주소에 보내지 않고 응답도 저장하지 않는다.
    final class LocalOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let localSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }()

    static var localConfiguration: URLSessionConfiguration { localSession.configuration }

    static func legacyError(_ message: String) -> String {
        message == TSAccess.AccessError.notInstalled.errorDescription ? "Connect Tailscale to continue." : message
    }

    static func legacyPath(_ path: String?, relay: String?) -> String? {
        guard path == "peer-relay" else { return path }
        guard let region = relay?.trimmingCharacters(in: .whitespacesAndNewlines), !region.isEmpty else { return nil }
        return "relay:" + region
    }

    static func legacyStatus(_ status: NSDictionary) -> NSDictionary {
        let result = status.mutableCopy() as! NSMutableDictionary
        if let message = status["networkError"] as? String { result["networkError"] = legacyError(message) }
        if let displays = status["displays"] as? [[String: Any]] {
            result["displays"] = displays.map { row in row.filter { $0.key != "hdr" } }
        }
        if let sessions = status["sessions"] as? [[String: Any]] {
            result["sessions"] = sessions.map { row in
                var copy = row
                copy["networkPath"] = legacyPath(row["networkPath"] as? String, relay: row["bareumRelay"] as? String)
                return copy
            }
        }
        return result
    }

    static func localURL(_ path: String) -> URL? {
        guard path.hasPrefix("/"), !path.hasPrefix("//"),
              var parts = URLComponents(url: TSAccess.localURL, resolvingAgainstBaseURL: false) else { return nil }
        parts.path = path
        guard let url = parts.url, url.scheme == "http", url.host == "127.0.0.1",
              url.port == Int(BareumIdentity.localPort), url.user == nil, url.password == nil else { return nil }
        return url
    }

    // 열쇠를 실은 요청은 이 함수 밖으로 돌려주지 않는다.
    static func localRequest(_ method: String, _ path: String, _ body: Data?, _ timeout: TimeInterval,
                             root: Bool = BareumCLI.isRoot,
                             readKey: () -> String? = { LocalKeyStore.read() },
                             session: URLSession = localSession) -> TailRemoteCLI.LocalRequestResult {
        guard !root else { return .transportError(rootError) }
        guard let url = localURL(path) else { return .transportError("Invalid local API URL.") }
        guard let key = readKey(), LocalKeyStore.isValidKey(key) else { return .notRunning }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField: LocalKeyStore.headerName)
        if method != "GET" && method != "HEAD" {
            req.setValue(TSAccess.localURL.absoluteString, forHTTPHeaderField: "Origin")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        var result: TailRemoteCLI.LocalRequestResult = .transportError("Could not reach local \(BareumIdentity.productName) host.")
        session.dataTask(with: req) { data, response, error in
            if let http = response as? HTTPURLResponse {
                result = .response(http.statusCode, data)
            } else if (error as? URLError)?.code == .cannotConnectToHost {
                result = .notRunning
            }
            sem.signal()
        }.resume()
        sem.wait()
        return result
    }

    struct Sharing {
        let original: BareumOriginalPresence?
        let reason: String?
        var url: String?
        var urls: [String] = []
        fileprivate var token: String?

        var code: String? {
            guard reason == nil else { return nil }
            return token.flatMap { DirectNetworkConfig.isShortToken($0) ? $0 : nil }
        }

        func publicError(_ message: String?) -> String? {
            BareumCLI.publicError(message, code: token)
        }

        func directFailure(_ message: String?, port: Int?) -> String {
            if let reason { return reason }
            if let port, !DirectNetworkConfig.isValidPort(port) { return BareumIdentity.directPortError }
            return publicError(message) ?? "Could not update Direct Network settings."
        }
    }

    static func sharing(request: TailRemoteCLI.Request, status: NSDictionary? = nil,
                        direct: NSDictionary? = nil) -> Sharing {
        let lan = direct ?? status?["direct"] as? NSDictionary
        let token = lan?["token"] as? String
        guard case .response(200, let data?) = request("GET", BareumStatus.path, nil, 0.75),
              let gate = try? JSONDecoder().decode(BareumStatus.self, from: data) else {
            return Sharing(original: nil, reason: "Could not verify remote access.", token: token)
        }
        if gate.needsReview {
            return Sharing(original: gate.original, reason: unreadableSettings, token: token)
        }
        guard gate.server == .listening, gate.startupError == nil else {
            return Sharing(original: gate.original, reason: "The local server is not ready for remote access.", token: token)
        }
        guard !gate.remoteBlocked else {
            return Sharing(original: gate.original, reason: "Remote access is blocked.", token: token)
        }
        return Sharing(original: gate.original, reason: nil,
                       url: gate.tailnetEnabled ? status?["url"] as? String : nil,
                       urls: lan?["urls"] as? [String] ?? [],
                       token: token)
    }

    static let unreadableSettings = "Could not read settings. Review them in Bareum Remote before enabling remote access."

    // 시작 실패 기록에는 비교할 코드가 없다. 기록의 문구를 그대로 내보내지 않는다.
    static func startupFailure(_ message: String?) -> String? {
        message.map { _ in "The local server failed to start. Check Bareum Remote for details." }
    }

    static func offlineDirect() throws -> DirectNetworkConfig {
        guard !BareumSettings.needsReview(SettingsStore.readDictionary()) else {
            throw BareumAccessError.needsReview
        }
        return SettingsStore.loadDirectNetwork()
    }

    static func directDescription(enabled: Bool, port: UInt16) -> String {
        guard enabled else { return "disabled (port \(port))" }
        return "enabled (port \(port); starts on next `\(BareumIdentity.commandName) start`)"
    }

    static func publicError(_ message: String?, status: NSDictionary?) -> String? {
        publicError(message, code: (status?["direct"] as? NSDictionary)?["token"] as? String)
    }

    static func publicError(_ message: String?, code: String? = nil) -> String? {
        guard let message, !message.isEmpty else { return nil }
        let redacted: String
        if let code, !code.isEmpty {
            redacted = redactKnownCode(code, in: message)
        } else {
            redacted = message.replacing(#/[\p{L}\p{N}_]+/#) { match in
                let word = String(match.output)
                if DirectNetworkConfig.isShortToken(word) { return "[redacted]" }
                // 숫자가 있는 소문자 코드도 가리고, 소문자로 된 일반 낱말은 보존한다.
                if word.utf8.contains(where: { (48...57).contains($0) }),
                   DirectNetworkConfig.isShortToken(word.uppercased()) { return "[redacted]" }
                return word
            }
        }
        return redacted.replacingOccurrences(of: #"(?i)(/t/|token=)[^\s/?&#"'<>,;)]+"#,
                                             with: "$1[redacted]", options: .regularExpression)
    }

    private static func redactKnownCode(_ code: String, in message: String) -> String {
        guard DirectNetworkConfig.isShortToken(code) else {
            return message.replacingOccurrences(of: code, with: "[redacted]", options: [.caseInsensitive, .literal])
        }
        let pattern = code.map { character in
            switch character {
            case "0": return "[0O]"
            case "1": return "[1IL]"
            default: return String(character)
            }
        }.joined(separator: #"[ \t\r\n-]*"#)
        return message.replacingOccurrences(of: "(?i)" + pattern, with: "[redacted]", options: .regularExpression)
    }
}
