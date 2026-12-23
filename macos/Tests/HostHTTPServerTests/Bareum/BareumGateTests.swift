import Foundation
import os
import XCTest
@testable import TailRemote

final class BareumGateTests: XCTestCase {
    private let handlerCalls = OSAllocatedUnfairLock(initialState: 0)
    private let verifiedProxy = OSAllocatedUnfairLock(initialState: false)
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
        try Data("<title>Fixture</title><script></script>".utf8).write(to: root.appendingPathComponent("index.html"))
        try Data("/* fixture */".utf8).write(to: root.appendingPathComponent("style.css"))
        let translations = root.appendingPathComponent("i18n")
        try FileManager.default.createDirectory(at: translations, withIntermediateDirectories: false)
        try Data(#"{"label":"한국어"}"#.utf8).write(to: translations.appendingPathComponent("ko.json"))
        let file = root.appendingPathComponent("style.css")
        let instance = HostHTTPServer(
            webRoot: root, port: 0,
            handler: { [handlerCalls] request in
                handlerCalls.withLock { $0 += 1 }
                if request.path == BareumStatus.path,
                   let response = try await BareumStatusMonitor.shared.response(to: request) { return response }
                return try .json(["fixture": true, "sessionID": "fixture"])
            },
            createUpload: { _, _, _, _, _, _ in (file, nil, "fixture", nil) },
            downloadLookup: { _ in (file, "sample.css") },
            tailscaleProxyVerifier: { [verifiedProxy] _, _, _ in verifiedProxy.withLock { $0 } }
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

    private func request(
        _ method: String, _ path: String, lane: Lane, authenticated: Bool = true,
        authority: String? = nil, extraHeaders: [String] = [], body: String = ""
    ) throws -> WireResponse {
        let port = lane == .lan ? lanPort : localPort
        let host = authority ?? (lane == .tailnet ? proxyHost : "127.0.0.1:\(port)")
        let origin = (lane == .tailnet ? "https://" : "http://") + host
        var headers = ["Host: \(host)", "Origin: \(origin)", "Content-Length: \(body.utf8.count)"]
        if !extraHeaders.contains(where: { $0.lowercased().hasPrefix("connection:") }) {
            headers.append("Connection: close")
        }
        if lane == .tailnet && !extraHeaders.contains(where: { $0.lowercased().hasPrefix("x-forwarded-for:") }) {
            headers.append("X-Forwarded-For: 192.0.2.10")
        }
        if lane == .lan && !extraHeaders.contains(where: { $0.lowercased().hasPrefix("cookie:") }) {
            headers.append("Cookie: \(BareumIdentity.lanCookieName)=\(fixtureCode)")
        }
        if authenticated { headers.append("\(LocalKeyStore.headerName): \(server.localKey)") }
        headers.append(contentsOf: extraHeaders)
        let wire = (["\(method) \(path) HTTP/1.1"] + headers).joined(separator: "\r\n") + "\r\n\r\n"
        let client = try TCPClient(port: port)
        try client.write(wire + body)
        return try client.response(head: method == "HEAD")
    }

    private var routes: [(String, String)] {
        [
            ("GET", "/"), ("GET", "/display/1"), ("HEAD", "/"), ("GET", "/style.css"),
            ("GET", "/i18n/ko.json"), ("GET", "/t/\(fixtureCode)"), ("GET", "/T/\(fixtureCode)"),
            ("GET", "/?token=\(fixtureCode)"), ("POST", "/api/auth"),
            ("GET", "/api/status"), ("GET", BareumStatus.path), ("GET", "/api/device"), ("GET", "/api/peers"),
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
        verifiedProxy.withLock { $0 = true }
        try assertDenied(.tailnet)
        await server.markRemoteUnavailable()
        XCTAssertEqual(try request("GET", "/", lane: .tailnet).status, 403)
    }

    func testLANDeniesAllRoutes() throws {
        try assertDenied(.lan)
    }

    func testLocalRequiresKeyAndRetainsManagementAndStaticRoutes() async throws {
        XCTAssertEqual(try request("GET", "/api/status", lane: .local, authenticated: false).status, 403)
        XCTAssertEqual(try request("GET", "/api/status", lane: .local).json["fixture"] as? Bool, true)
        let statusReply = try request("GET", BareumStatus.path, lane: .local)
        XCTAssertEqual(statusReply.status, 200)
        XCTAssertTrue(try JSONDecoder().decode(BareumStatus.self, from: statusReply.body).remoteBlocked)
        XCTAssertEqual(try request("POST", "/api/direct", lane: .local).status, 200)
        XCTAssertEqual(try request("GET", "/", lane: .local).status, 200)
        XCTAssertEqual(try request("GET", "/style.css", lane: .local).body, Data("/* fixture */".utf8))
    }

    func testRemoteDeniesHTTPMethodsAndWebSocketUpgrade() throws {
        verifiedProxy.withLock { $0 = true }
        // IANA에 등록된 HTTP 메서드와 등록되지 않은 시험용 메서드다.
        let methods = [
            "ACL", "BASELINE-CONTROL", "BIND", "CHECKIN", "CHECKOUT", "CONNECT", "COPY", "DELETE",
            "GET", "HEAD", "LABEL", "LINK", "LOCK", "MERGE", "MKACTIVITY", "MKCALENDAR", "MKCOL",
            "MKREDIRECTREF", "MKWORKSPACE", "MOVE", "OPTIONS", "ORDERPATCH", "PATCH", "POST", "PRI",
            "PROPFIND", "PROPPATCH", "PUT", "QUERY", "REBIND", "REPORT", "SEARCH", "TRACE", "UNBIND",
            "UNCHECKOUT", "UNLINK", "UNLOCK", "UPDATE", "UPDATEREDIRECTREF", "VERSION-CONTROL", "FIXTURE"
        ]
        let upgradeHeaders = ["Connection: Upgrade", "Upgrade: websocket",
                              "Sec-WebSocket-Version: 13", "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=="]
        for lane in [Lane.lan, .tailnet] {
            for method in methods {
                let response = try request(method, "/api/status", lane: lane)
                XCTAssertEqual(response.status, 403, "\(lane) \(method)")
                XCTAssertEqual(response.json["error"] as? String, method == "HEAD" ? nil : "Remote access is disabled.")
            }
            let response = try request("GET", "/api/status", lane: lane, extraHeaders: upgradeHeaders)
            XCTAssertEqual(response.status, 403)
            XCTAssertEqual(response.json["error"] as? String, "Remote access is disabled.")
        }
    }

    func testMethodPathAndHeaderMatrixOnLocalAndLANPorts() throws {
        let localHeaders: [[String]] = [
            [], ["Forwarded: for=192.0.2.10"], ["X-Forwarded-Proto: https"],
            ["Tailscale-User-Name: fixture"], ["X-Forwarded-Host: host.example"]
        ]
        let lanHeaders: [[String]] = [
            [], ["Cookie: fixture=invalid"], ["Connection: Upgrade", "Upgrade: websocket"]
        ]

        for verified in [false, true] {
            verifiedProxy.withLock { $0 = verified }
            for authenticated in [false, true] {
                for (lane, variants) in [(Lane.local, localHeaders), (.lan, lanHeaders)] {
                    for headers in variants where lane == .lan || verified || !authenticated || !headers.isEmpty {
                        for method in ["GET", "HEAD", "POST", "DELETE"] {
                            for path in ["/", "/style.css", BareumStatus.path, "/api/offer", "/api/files/upload"] {
                                let reply = try request(method, path, lane: lane, authenticated: authenticated,
                                                        extraHeaders: headers)
                                XCTAssertEqual(reply.status, 403, "\(lane) \(method) \(path)")
                                XCTAssertNil(reply.headers["set-cookie"])
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(handlerCalls.withLock { $0 }, 0)
    }

    func testForwardingHeadersAndLocalhostDoNotGrantLocalAccess() throws {
        for header in ["X-Forwarded-For: 127.0.0.1", "Forwarded: for=127.0.0.1",
                       "X-Forwarded-Host: localhost", "X-Forwarded-Proto: http"] {
            let response = try request("GET", "/api/status", lane: .local, extraHeaders: [header])
            XCTAssertEqual(response.status, 403, header)
        }
        XCTAssertEqual(try request("GET", "/api/status", lane: .local, authority: "localhost:\(localPort)").status, 403)
        XCTAssertEqual(try request("GET", "/api/status", lane: .local, authority: "[::1]:\(localPort)",
                                   extraHeaders: ["X-Forwarded-For: 2001:db8::10"]).status, 403)
    }

    func testVerifiedProxyWithLoopbackAuthorityIsNotLocal() throws {
        verifiedProxy.withLock { $0 = true }
        let response = try request("GET", "/api/status", lane: .local)
        XCTAssertEqual(response.status, 403)
        XCTAssertEqual(response.json["error"] as? String, "Remote access is disabled.")
    }

    func testIPv6ClientCannotUseDirectListener() async throws {
        let listener = TailHTTPServer(host: "::1", port: 0)
        let instance = try XCTUnwrap(server)
        let task = Task { try await listener.run { await instance.httpResponseDirect(to: $0) } }
        do {
            try await listener.waitUntilListening()
            let boundPort = await listener.listeningPort
            let port = try XCTUnwrap(boundPort)
            var request = URLRequest(url: URL(string: "http://[::1]:\(port)/api/status")!)
            request.setValue("\(BareumIdentity.lanCookieName)=\(fixtureCode)", forHTTPHeaderField: "Cookie")
            let configuration = URLSessionConfiguration.ephemeral
            configuration.connectionProxyDictionary = [:]
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 403)
            XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String: String])?["error"],
                           "Remote access is disabled.")
        } catch {
            await listener.stop()
            task.cancel()
            throw error
        }
        await listener.stop()
        try await task.value
    }

    func testLocalTranslationsAreServedOnlyFromLanguageFiles() throws {
        let response = try request("GET", "/i18n/ko.json", lane: .local)
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(response.headers["content-type"], "application/json; charset=utf-8")
        XCTAssertEqual(response.json["label"] as? String, "한국어")
        XCTAssertEqual(try request("GET", "/i18n/ko.json", lane: .local, authenticated: false).status, 403)
        for path in ["/i18n/unknown.json", "/i18n/ko1.json", "/i18n/nested/ko.json"] {
            XCTAssertEqual(try request("GET", path, lane: .local).status, 404)
        }
    }

    func testNewCookieIsIssuedReadAndClearedInAuthenticationFixture() async throws {
        await server.allowRemoteForCookieFixture()
        let issued = try request("GET", "/t/\(fixtureCode)", lane: .lan)
        let cookie = try XCTUnwrap(issued.headers["set-cookie"])
        XCTAssertTrue(cookie.hasPrefix("bareum-remote-lan="))
        XCTAssertEqual(try request("GET", "/api/status", lane: .lan).status, 200)
        let stale = try request("GET", "/api/status", lane: .lan, extraHeaders: ["Cookie: bareum-remote-lan=stale"])
        XCTAssertEqual(stale.status, 401)
        XCTAssertTrue(stale.headers["set-cookie"]?.hasPrefix("bareum-remote-lan=;") == true)
    }

    private enum Credential: CaseIterable { case valid, missing, wrong, empty, previous }
    private func prepare(_ code: String, require: Bool = true) async {
        // 첫 시험은 원격을 닫은 서버에서 실행한다.
    }

    private func matrix(_ lane: Lane, require: Bool = true) async throws {
        verifiedProxy.withLock { $0 = lane == .tailnet }
        let valid = routes.filter { !$0.1.contains("future") && !$0.1.hasSuffix("/input") } +
            ["audio","stream","display"].map { ("POST", "/api/sessions/fixture/" + $0) }
        let paths = Array(Set(valid.map(\.1) + ["/api/future", "/api/sessions/fixture/input",
            "/api/displays/1/future", "/api/files/future", "/future"])).sorted()
        let name = lane == .lan ? BareumIdentity.lanCookieName : BareumIdentity.tailnetCookieName
        for credential in Credential.allCases {
            var failures = 0
            var first = ""
            for (i, original) in paths.enumerated() {
                for method in ["GET","HEAD","POST","DELETE","PUT"] {
                    let old = DirectNetworkConfig.generateToken()
                    await prepare(old, require: require)
                    let cookieLane = lane == .local ? Lane.lan : lane
                    let before = try request("GET", "/t/" + old, lane: cookieLane)
                    await prepare(credential == .empty ? "" : fixtureCode, require: require)
                    var headers = ["Cookie: unrelated=x"]
                    var candidate = fixtureCode
                    switch credential {
                    case .valid:
                        let login = try request("GET", "/t/" + fixtureCode, lane: cookieLane)
                        headers = ["Cookie: " + (login.headers["set-cookie"]?.components(separatedBy: ";").first ?? "")]
                    case .wrong: headers = ["Cookie: \(name)=wrong"]; candidate = "wrong"
                    case .empty: headers = ["Cookie: \(name)="]; candidate = ""
                    case .missing: candidate = ""
                    case .previous:
                        headers = ["Cookie: " + (before.headers["set-cookie"]?.components(separatedBy: ";").first ?? "")]
                        candidate = old
                    }
                    let path = original.replacingOccurrences(of: fixtureCode, with: candidate)
                    let reply = try request(method, path, lane: lane, extraHeaders: headers,
                        body: original == "/api/auth" ? "{\"token\":\"\(candidate)\"}" : "")
                    let html = original == "/" || original == "/display/1"
                    let asset = html || original == "/style.css" || original == "/i18n/ko.json"
                    let login = original.contains(fixtureCode) || original == "/api/auth"
                    let listed = valid.contains { $0 == method && $1 == original } || (asset && method == "HEAD")
                    let free = lane == .tailnet && (!require || ["/api/device","/api/control-state"].contains(original))
                    let auth = credential == .valid || (lane == .tailnet && !require)
                    let expected: Int
                    if !listed { expected = 403 }
                    else if lane == .local { expected = login && original.hasPrefix("/t/") || original.hasPrefix("/T/") ? 404 : 200 }
                    else if credential == .empty { expected = 401 }
                    else if original == BareumStatus.path { expected = 403 }
                    else if login { expected = auth ? (method == "POST" ? 200 : 302) : 401 }
                    else if !asset && !free && !auth { expected = 401 }
                    else if ["/api/direct","/api/update/check"].contains(original) ||
                        (lane == .lan && ["/api/peers","/api/wake"].contains(original)) { expected = 403 }
                    else { expected = 200 }
                    let inline = reply.body.range(of: Data("__trInitialStatus".utf8)) != nil
                    if reply.status != expected || (html && method == "GET" && inline != (expected == 200 && (auth || lane == .local))) {
                        if failures == 0 { first = "\(i) \(method) \(reply.status) expected \(expected)" }
                        failures += 1
                    }
                }
            }
            XCTAssertEqual(failures, 0, "\(lane) \(credential) \(first)")
        }
    }

    func testLocalMatrix() async throws { try await matrix(.local) }
    func testLANMatrix() async throws { try await matrix(.lan) }
    func testTailnetMatrix() async throws { try await matrix(.tailnet) }
    func testOpenTailnetMatrix() async throws { try await matrix(.tailnet, require: false) }
}
