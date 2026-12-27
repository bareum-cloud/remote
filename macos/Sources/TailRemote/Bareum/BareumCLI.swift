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
        let registration: String
        if let login {
            registration = BareumLoginItem.description(login)
        } else {
            let state = loginStatus()
            registration = state == .requiresApproval ? "Launch at Login: requires approval"
                : BareumLoginItem.description(state == .enabled)
        }
        return [original.message(korean: false), code.map { "Access code: " + $0 }, registration].compactMap { $0 }
    }

    // 로컬 열쇠를 다른 주소에 보내지 않고 응답도 저장하지 않는다.
    private final class LocalOnly: NSObject, URLSessionTaskDelegate {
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
                             readKey: () -> String? = { LocalKeyStore.read() }) -> TailRemoteCLI.LocalRequestResult {
        guard !isRoot else { return .transportError(rootError) }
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
        localSession.dataTask(with: req) { data, response, error in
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
            token.flatMap { DirectNetworkConfig.isShortToken($0) ? $0 : nil }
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
        guard case .response(200, let data?) = request("GET", BareumStatus.path, nil, 0.75),
              let gate = try? JSONDecoder().decode(BareumStatus.self, from: data) else {
            return Sharing(original: nil, reason: "Could not verify remote access.")
        }
        if gate.needsReview {
            return Sharing(original: gate.original, reason: unreadableSettings)
        }
        guard gate.server == .listening, gate.startupError == nil else {
            return Sharing(original: gate.original, reason: "The local server is not ready for remote access.")
        }
        guard !gate.remoteBlocked else {
            return Sharing(original: gate.original, reason: "Remote access is blocked.")
        }
        let lan = direct ?? status?["direct"] as? NSDictionary
        return Sharing(original: gate.original, reason: nil,
                       url: gate.tailnetEnabled ? status?["url"] as? String : nil,
                       urls: lan?["urls"] as? [String] ?? [],
                       token: lan?["token"] as? String)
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

    // 오류는 표시용 여섯 자리 코드와 별개로 이전 형식의 값과 공유 URL도 거른다.
    static func publicError(_ message: String?, code: String?) -> String? {
        guard let message, !message.isEmpty, let code, !code.isEmpty,
              !message.localizedCaseInsensitiveContains(code),
              !message.localizedCaseInsensitiveContains("/t/"),
              !message.localizedCaseInsensitiveContains("token=") else { return nil }
        if DirectNetworkConfig.isShortToken(code), DirectNetworkConfig.normalizeShortCandidate(message).contains(code) {
            return nil
        }
        return message
    }
}
