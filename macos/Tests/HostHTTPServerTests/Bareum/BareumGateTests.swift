import Foundation
import XCTest
@testable import TailRemote

final class BareumGateTests: XCTestCase {
    private let proxyHost = "host.example:7453"
    private let fixtureCode = "A3K9M7"
    private var root: URL!
    private var server: HostHTTPServer!
    private var runTask: Task<Void, Error>!
    private var localPort: UInt16 = 0
    private var lanPort: UInt16 = 0

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try Data("<title>Fixture</title>".utf8).write(to: root.appendingPathComponent("index.html"))
        try Data("/* fixture */".utf8).write(to: root.appendingPathComponent("style.css"))
        let file = root.appendingPathComponent("style.css")
        let instance = HostHTTPServer(
            webRoot: root, port: 0,
            handler: { _ in try .json(["fixture": true]) },
            createUpload: { _, _, _, _, _, _ in throw SocketFailure("fixture upload") },
            downloadLookup: { _ in (file, "sample.css") },
            tailscaleProxyVerifier: { _, _, _ in true }
        )
        server = instance
        runTask = Task { try await instance.run() }
        try await instance.waitUntilListening()
        let boundPort = await instance.listeningPort
        localPort = try XCTUnwrap(boundPort)
        await instance.setRemoteURL(URL(string: "https://\(proxyHost)")!)
        try await instance.configureDirect(.init(enabled: true, port: 0, token: fixtureCode))
        lanPort = await instance.directBoundPort
        XCTAssertNotEqual(lanPort, 0)
    }

    override func tearDown() async throws {
        await server?.stop()
        runTask?.cancel()
        _ = await runTask?.result
        if let root { try FileManager.default.removeItem(at: root) }
    }

    private enum Lane { case local, tailnet, lan }

    private func request(_ method: String, _ path: String, lane: Lane, authenticated: Bool = true) throws -> WireResponse {
        let port = lane == .lan ? lanPort : localPort
        let host = lane == .tailnet ? proxyHost : "127.0.0.1:\(port)"
        let origin = (lane == .tailnet ? "https://" : "http://") + host
        let client = try TCPClient(port: port)
        var headers = ["Host: \(host)", "Origin: \(origin)", "Connection: close", "Content-Length: 0"]
        if lane == .tailnet { headers.append("X-Forwarded-For: 192.0.2.10") }
        if lane == .lan { headers.append("Cookie: tr_direct=\(fixtureCode)") }
        if authenticated { headers.append("\(LocalKeyStore.headerName): \(server.localKey)") }
        try client.write((["\(method) \(path) HTTP/1.1"] + headers).joined(separator: "\r\n") + "\r\n\r\n")
        return try client.response(head: method == "HEAD")
    }

    private var routes: [(String, String)] {
        [
            ("GET", "/"), ("GET", "/display/1"), ("HEAD", "/"), ("GET", "/style.css"),
            ("GET", "/i18n/ko.json"), ("GET", "/t/\(fixtureCode)"), ("GET", "/T/\(fixtureCode)"),
            ("GET", "/?token=\(fixtureCode)"), ("POST", "/api/auth"),
            ("GET", "/api/status"), ("GET", "/api/device"), ("GET", "/api/peers"),
            ("GET", "/api/control-state"), ("POST", "/api/control-state"), ("POST", "/api/wake"),
            ("POST", "/api/update/check"), ("POST", "/api/update/install"), ("POST", "/api/direct"),
            ("POST", "/api/offer"), ("POST", "/api/sessions/fixture/input"),
            ("GET", "/api/sessions/fixture/stats"), ("DELETE", "/api/sessions/fixture"),
            ("GET", "/api/drop-target"), ("POST", "/api/drop-target"),
            ("GET", "/api/clipboard"), ("POST", "/api/clipboard"),
            ("POST", "/api/displays"), ("DELETE", "/api/displays/1"), ("POST", "/api/displays/1/mode"),
            ("POST", "/api/files/upload"), ("GET", "/api/files/download?token=fixture"),
            ("GET", "/api/future")
        ]
    }

    private func assertDenied(_ lane: Lane) throws {
        for (method, path) in routes {
            let response = try request(method, path, lane: lane)
            XCTAssertEqual(response.status, 403, "\(lane) \(method) \(path)")
            XCTAssertNil(response.headers["set-cookie"])
        }
    }

    func testTailnetDeniesAllRoutes() async throws {
        try assertDenied(.tailnet)
        await server.markRemoteUnavailable()
        XCTAssertEqual(try request("GET", "/", lane: .tailnet).status, 403)
    }

    func testLANDeniesAllRoutes() throws {
        try assertDenied(.lan)
    }

    func testLocalRequiresKeyAndRetainsManagementAndStaticRoutes() throws {
        XCTAssertEqual(try request("GET", "/api/status", lane: .local, authenticated: false).status, 403)
        XCTAssertEqual(try request("GET", "/api/status", lane: .local).json["fixture"] as? Bool, true)
        XCTAssertEqual(try request("POST", "/api/direct", lane: .local).status, 200)
        XCTAssertEqual(try request("GET", "/", lane: .local).status, 200)
        XCTAssertEqual(try request("GET", "/style.css", lane: .local).body, Data("/* fixture */".utf8))
    }
}
