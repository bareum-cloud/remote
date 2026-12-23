import Foundation
@testable import TailRemote

private final class KeepRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func secondLoopback(_ server: HostHTTPServer, path: String, cookie: String? = nil) async throws -> WireResponse {
    let listener = TailHTTPServer(host: "::1", port: 0)
    let task = Task { try await listener.run { await server.httpResponseDirect(to: $0) } }
    do {
        try await listener.waitUntilListening()
        guard let port = await listener.listeningPort else { throw SocketFailure("listen") }
        var request = URLRequest(url: URL(string: "http://[::1]:\(port)" + path)!)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        let client = URLSession(configuration: config, delegate: KeepRedirect(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let (body, response) = try await client.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SocketFailure("response") }
        await listener.stop()
        try await task.value
        var headers = [String:String]()
        headers["set-cookie"] = http.value(forHTTPHeaderField: "Set-Cookie")
        return WireResponse(status: http.statusCode, headers: headers, body: body)
    } catch {
        await listener.stop()
        task.cancel()
        throw SocketFailure("IPv6 loopback")
    }
}
