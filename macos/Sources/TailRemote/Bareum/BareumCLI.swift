import Foundation
import ServiceManagement

struct BareumCLI {
    static var isRoot: Bool { getuid() == 0 || geteuid() == 0 }

    var root = Self.isRoot
    var loginStatus: () -> SMAppService.Status = { SMAppService.mainApp.status }
    var unregister: () throws -> Void = { try SMAppService.mainApp.unregister() }

    func loginOff(emit: (String) -> Void) -> Int32 {
        BareumLoginItem.turnOff(status: loginStatus, unregister: unregister, emit: emit)
    }

    private static func usesLocalCredentials(_ path: String) -> Bool {
        path == BareumStatus.path || path == "/api/status" || path == "/api/direct"
    }

    static func authorize(_ request: inout URLRequest, key: String?, root: Bool = isRoot) -> Bool {
        let protected = usesLocalCredentials(request.url?.path ?? "")
        if protected && (root || key == nil) { return false }
        if let key { request.setValue(key, forHTTPHeaderField: LocalKeyStore.headerName) }
        return true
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
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }()

    static func session(for path: String) -> URLSession {
        usesLocalCredentials(path) ? localSession : .shared
    }
}
