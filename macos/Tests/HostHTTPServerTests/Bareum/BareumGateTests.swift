import Foundation
import os
import XCTest
@testable import TailRemote

final class BareumGateTests: XCTestCase {
    private let offerAction = OSAllocatedUnfairLock<(@Sendable () async -> Void)?>(initialState: nil)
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
            handler: { [handlerCalls, offerAction] request in
                if request.path == "/api/offer" {
                    if let action = offerAction.withLock({ $0 }) { await action() }
                    return try .json(["sessionID": request.direct ? "lan" : "tailnet"])
                }
                handlerCalls.withLock { $0 += 1 }
                if request.path == BareumStatus.path,
                   let response = try await BareumStatusMonitor.shared.response(to: request) { return response }
                return try .json(["fixture": true])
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
        authority: String? = nil, includeOrigin: Bool = true, extraHeaders: [String] = [], body: String = ""
    ) throws -> WireResponse {
        let port = lane == .lan ? lanPort : localPort
        let host = authority ?? (lane == .tailnet ? proxyHost : "127.0.0.1:\(port)")
        let origin = (lane == .tailnet ? "https://" : "http://") + host
        var headers = ["Host: \(host)", "Content-Length: \(body.utf8.count)"]
        if includeOrigin && !extraHeaders.contains(where: { $0.hasPrefix("Origin:") }) { headers.append("Origin: \(origin)") }
        if !extraHeaders.contains(where: { $0.lowercased().hasPrefix("connection:") }) {
            headers.append("Connection: close")
        }
        if lane == .tailnet && !extraHeaders.contains(where: { $0.lowercased().hasPrefix("x-forwarded-for:") }) {
            headers.append("X-Forwarded-For: 192.0.2.10")
        }
        if authenticated && lane == .lan && !extraHeaders.contains(where: { $0.lowercased().hasPrefix("cookie:") }) {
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
            XCTAssertEqual(response.status, 403, "\(lane) \(method)")
            XCTAssertTrue(response.headers["set-cookie"] == nil)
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

    // 준비된 관문에 맞는 쿠키로 와도 웹소켓 전환은 받지 않는다.
    func testReadyGateDeniesUpgradeEvenWhenSignedIn() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode)
        for lane in [Lane.lan, .tailnet] {
            let login = try request("GET", "/t/" + fixtureCode, lane: lane)
            let cookie = "Cookie: " + (try XCTUnwrap(login.headers["set-cookie"])).components(separatedBy: ";")[0]
            XCTAssertEqual(try request("GET", "/api/status", lane: lane, extraHeaders: [cookie]).status, 200)
            let reply = try request("GET", "/api/status", lane: lane,
                                    extraHeaders: [cookie, "Connection: Upgrade", "Upgrade: websocket"])
            XCTAssertEqual(reply.status, 403)
        }
        XCTAssertEqual(handlerCalls.withLock { $0 }, 2)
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
                                XCTAssertTrue(reply.headers["set-cookie"] == nil)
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
        server.bareum.install(.init())
        await server.bareum.replace(code: code, key: Data(repeating: 1, count: 32), require: require)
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

    func testCookieScopeExpiryAndPublicDevice() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode)
        var values: [String] = []
        for lane in [Lane.lan, .tailnet] {
            let login = try request("POST", "/api/auth", lane: lane, body: "{\"token\":\"\(fixtureCode)\"}")
            let cookie = try XCTUnwrap(login.headers["set-cookie"])
            XCTAssertTrue(cookie.contains("Max-Age=2592000") && cookie.contains("HttpOnly") &&
                          cookie.contains("SameSite=Lax") && cookie.contains("Path=/"))
            XCTAssertEqual(cookie.contains("Secure"), lane == .tailnet)
            XCTAssertFalse(cookie.contains(fixtureCode))
            let pair = cookie.components(separatedBy: ";")[0]
            let value = pair.components(separatedBy: "=")[1]
            XCTAssertTrue(value.count == 64 && value.allSatisfy(\.isHexDigit))
            values.append(value)
            if lane == .lan {
                XCTAssertEqual(try request("GET", "/api/peers?refresh=1", lane: lane, extraHeaders: ["Cookie: " + pair]).status, 403)
                XCTAssertEqual(try request("GET", "/api/device", lane: lane).status, 401)
            }
            XCTAssertEqual(try request("POST", "/api/unlock", lane: lane, extraHeaders: ["Cookie: " + pair]).status, 403)
            XCTAssertEqual(try request("GET","/api/status", lane: lane, extraHeaders: ["Cookie: " + pair]).status, 200)
        }
        XCTAssertTrue(values[0] != values[1])
        let stale = try request("GET", "/api/status", lane: .tailnet,
                                extraHeaders: ["Cookie: \(BareumIdentity.tailnetCookieName)=" + values[0]])
        XCTAssertEqual(stale.status, 401)
        XCTAssertNil(stale.headers["set-cookie"], "거절이 쿠키를 지우면 새로 받은 쿠키까지 사라질 수 있다")
        let device = try request("GET","/api/device",lane: .tailnet)
        XCTAssertEqual(Set(device.json.keys), ["service","viewing"])
        XCTAssertEqual(device.json["service"] as? String, BareumIdentity.deviceService)
        XCTAssertEqual(PeerDiscovery.resolvePeerDisplayName(hostName: "", dnsName: "fixture.example"), "fixture")
        for method in ["GET","POST"] {
            XCTAssertEqual(Set(try request(method,"/api/control-state",lane: .tailnet).json.keys), ["viewing"])
        }
        await server.markRemoteUnavailable()
        XCTAssertEqual(try request("GET", "/", lane: .tailnet).status, 503)
    }

    func testUnsignedPathVariantsNeverReachTheHandler() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode)
        // URL 로 바꾸면 점 경로가 서버에 닿기 전에 사라질 수 있어 요청 줄에 그대로 쓴다.
        let variants = [("/%61pi/status", 401), ("//api/status", 403), ("/api//status", 403),
                        ("/api/x/../status", 403), ("/api/./status", 403), ("/i18n/../api/status", 404),
                        ("/API/status", 403), ("/api/Status", 403)]
        for lane in [Lane.lan, .tailnet] {
            for (path, expected) in variants {
                let reply = try request("GET", path, lane: lane, authenticated: false)
                XCTAssertEqual(reply.status, expected, "\(lane) \(path)")
                XCTAssertNil(reply.headers["set-cookie"])
            }
        }
        XCTAssertEqual(handlerCalls.withLock { $0 }, 0)
    }

    func testMutationsRequireMatchingOriginEvenWhenSignedIn() async throws {
        await prepare(fixtureCode)
        for lane in [Lane.local, .lan, .tailnet] {
            verifiedProxy.withLock { $0 = lane == .tailnet }
            var headers: [String] = []
            var actions = [("POST", "/api/direct")]
            if lane != .local {
                let login = try request("GET", "/t/" + fixtureCode, lane: lane, authenticated: false)
                let pair = try XCTUnwrap(login.headers["set-cookie"]).components(separatedBy: ";")[0]
                headers = ["Cookie: " + pair]
                actions = [("POST", "/api/offer"), ("POST", "/api/clipboard"),
                           ("POST", "/api/files/upload"), ("DELETE", "/api/sessions/fixture")]
                if lane == .tailnet { actions.append(("POST", "/api/control-state")) }
                let auth = try request("POST", "/api/auth", lane: lane, authenticated: false,
                                       includeOrigin: false, body: "{\"token\":\"\(fixtureCode)\"}")
                XCTAssertEqual(auth.status, 403)
                XCTAssertNil(auth.headers["set-cookie"])
            }
            for (method, path) in actions {
                for origin in [[], ["Origin: https://other.example"]] {
                    let reply = try request(method, path, lane: lane, authenticated: lane == .local,
                                            includeOrigin: false, extraHeaders: headers + origin)
                    XCTAssertEqual(reply.status, 403, "\(lane) \(method) \(path) \(origin)")
                }
                let accepted = try request(method, path, lane: lane, authenticated: lane == .local, extraHeaders: headers)
                XCTAssertEqual(accepted.status, 200, "\(lane) \(method) \(path)")
            }
        }
    }

    func testLoginLimitsUseThePeerAndIgnoreClientForwardingHeaders() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode)
        for lane in [Lane.lan, .tailnet] {
            func login(_ value: String, claimed: Int, peer: Int = 10) throws -> WireResponse {
                // 테일넷에서는 프록시가 끝에 붙인 주소만 기기를 가리킨다.
                let forwarded = "192.0.2.\(claimed)" + (lane == .tailnet ? ", 192.0.2.\(peer)" : "")
                return try request("POST", "/api/auth", lane: lane, authenticated: false,
                                   extraHeaders: ["X-Forwarded-For: " + forwarded], body: "{\"token\":\"\(value)\"}")
            }
            for i in 1...5 { XCTAssertEqual(try login("wrong", claimed: i).status, 401, "\(lane)") }
            XCTAssertEqual(try login(fixtureCode, claimed: 6).status, 429, "\(lane)")
            if lane == .tailnet {
                XCTAssertEqual(try login(fixtureCode, claimed: 6, peer: 11).status, 200)
                XCTAssertEqual(try login(fixtureCode, claimed: 6).status, 429)
            }
        }
    }

    func testFourthLinkLoginIsLimitedOnBothLanes() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode)
        for lane in [Lane.lan, .tailnet] {
            for path in ["/t/wrong", "/?token=wrong", "/T/wrong"] {
                XCTAssertEqual(try request("GET", path, lane: lane, authenticated: false).status, 401, "\(lane)")
            }
            let limited = try request("GET", "/t/" + fixtureCode, lane: lane, authenticated: false)
            XCTAssertEqual(limited.status, 429, "\(lane)")
            XCTAssertTrue((1...60).contains(Int(limited.headers["retry-after"] ?? "") ?? 0))
            XCTAssertNil(limited.headers["set-cookie"])
        }
    }

    func testThrottleAndOrigin() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode)
        for lane in [Lane.lan, .tailnet] {
            for _ in 0..<9 {
                let denied = try request("GET", "/api/status", lane: lane, extraHeaders: ["Cookie: other=x"])
                XCTAssertEqual(denied.status, 401)
                XCTAssertTrue(denied.json["authRequired"] as? Bool == true)
            }
            XCTAssertEqual(try request("POST", "/api/auth", lane: lane, extraHeaders: ["Origin: https://other.example"]).status, 403)
            for _ in 0..<5 {
                _ = try request("POST", "/api/auth", lane: lane, body: "{\"token\":\"invalid\"}")
            }
            let limited = try request("POST", "/api/auth", lane: lane, body: "{\"token\":\"\(fixtureCode)\"}")
            XCTAssertEqual(limited.status, 429)
            XCTAssertTrue((1...60).contains(Int(limited.headers["retry-after"] ?? "") ?? 0))
        }
    }

    func testOldOfferDoesNotSurviveRotation() async throws {
        let gate = server.bareum
        let kicked = OSAllocatedUnfairLock(initialState: [String]())
        let audits = OSAllocatedUnfairLock(initialState: 0)
        let key = Data(repeating: 2, count: 32)
        gate.install(.init(kick: { id in kicked.withLock { $0.append(id) } },
                           audit: { audits.withLock { $0 += 1 } }))
        XCTAssertEqual(try request("GET","/api/status",lane: .lan).status, 401)
        await gate.replace(code: fixtureCode, key: key, require: true)
        for lane in [Lane.lan, .tailnet] {
            verifiedProxy.withLock { $0 = lane == .tailnet }
            await gate.replace(code: fixtureCode, key: key, require: true)
            let before = audits.withLock { $0 }
            offerAction.withLock { action in
                action = {
                    await gate.replace(code: DirectNetworkConfig.generateToken(), key: key, require: true)
                    XCTAssertEqual(audits.withLock { $0 }, before)
                }
            }
            let result = try offer(lane)
            XCTAssertEqual(result.status, 503)
            XCTAssertEqual(result.headers["retry-after"], "1")
            XCTAssertTrue(gate.sessions.isEmpty)
            XCTAssertEqual(audits.withLock { $0 }, before + 1)
        }
        XCTAssertEqual(kicked.withLock { $0 }, ["lan", "tailnet"])
    }

    private func offer(_ lane: Lane) throws -> WireResponse {
        let response = try request("GET", "/t/" + fixtureCode, lane: lane)
        let pair = try XCTUnwrap(response.headers["set-cookie"]).components(separatedBy: ";")[0]
        return try request("POST", "/api/offer", lane: lane, extraHeaders: ["Cookie: " + pair])
    }

    func testRevokeBothLanesAndSingleDisconnect() async throws {
        verifiedProxy.withLock { $0 = true }
        let gate = server.bareum
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let key = Data(repeating: 3, count: 32)
        gate.install(.init(kick: { id in events.withLock { $0.append("-" + id) } },
                           connected: { session in events.withLock { $0.append("+" + session.id) } }))
        for rotate in [true, false] {
            events.withLock { $0 = [] }
            await gate.replace(code: fixtureCode, key: key, require: true)
            XCTAssertEqual(try offer(.tailnet).status, 200)
            XCTAssertEqual(try offer(.lan).status, 200)
            XCTAssertEqual(gate.sessions.count, 2)
            await gate.replace(code: fixtureCode, key: key, require: false)
            XCTAssertEqual(gate.sessions.count, 2)
            await gate.replace(code: rotate ? DirectNetworkConfig.generateToken() : fixtureCode, key: key, require: true)
            XCTAssertTrue(gate.sessions.isEmpty)
            XCTAssertEqual(events.withLock { $0.sorted() }, ["+lan","+tailnet","-lan","-tailnet"])
        }
        XCTAssertEqual(try offer(.lan).status, 200)
        await gate.disconnect("lan")
        XCTAssertTrue(gate.sessions.isEmpty)
        XCTAssertEqual(events.withLock { $0.last }, "-lan")
    }

    func testMissingCodeAndWindowBoundary() async throws {
        let gate = server.bareum
        let key = Data(repeating: 4, count: 32)
        gate.install(.init())
        for lane in [BareumLane.tailnet, .lan] {
            await gate.replace(code: "", key: key, require: false)
            XCTAssertFalse(gate.ready)
            for value in ["",lane.digest(gate.credentials)] {
                guard case .unavailable = gate.check(lane: lane, ip: "peer", login: nil, cookie: value) else { return XCTFail() }
            }
            await gate.replace(code: fixtureCode, key: key, require: true)
            for _ in 0..<5 {
                guard case .rejected = gate.check(lane: lane, ip: "peer", login: "bad", cookie: nil, now: 0) else { return XCTFail() }
            }
            guard case .limited = gate.check(lane: lane, ip: "peer", login: fixtureCode, cookie: nil, now: 59) else { return XCTFail() }
            guard case .allowed = gate.check(lane: lane, ip: "other", login: fixtureCode, cookie: nil, now: 59) else { return XCTFail() }
            guard case .allowed = gate.check(lane: lane, ip: "peer", login: fixtureCode, cookie: nil, now: 60) else { return XCTFail() }
        }
    }

    func testDeviceDiscoveryAndControlDirection() async throws {
        verifiedProxy.withLock { $0 = true }
        let ended = OSAllocatedUnfairLock(initialState: [String]())
        let gate = server.bareum
        gate.install(.init(viewing: { $0 == "192.0.2.10" }, end: { ip in ended.withLock { $0.append(ip) } }))
        await gate.replace(code: fixtureCode, key: Data(repeating: 3, count: 32), require: true)
        let headers = ["X-Forwarded-For: 192.0.2.9, 192.0.2.10"]
        let reply = try request("GET","/api/device",lane: .tailnet, extraHeaders: headers)
        let node = try XCTUnwrap(TSAccess.Node(dictionary: ["ID":"peer", "DNSName":"fixture.example", "OS":"macOS", "Online":true]))
        let url = try XCTUnwrap(node.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil))
        let peer = try XCTUnwrap(PeerDiscovery.parseOnlinePeer(data: reply.body, response: response, node: node, url: url, cached: nil, latencyMs: 1))
        XCTAssertTrue(peer.available && peer.viewing && peer.name == "fixture")
        let state = try request("GET", "/api/control-state", lane: .tailnet, extraHeaders: headers)
        let viewing = try XCTUnwrap(state.json["viewing"] as? Bool)
        XCTAssertNotNil(BareumDirection.error(viewing: viewing, switching: false))
        XCTAssertEqual(BareumDirection.conflict.status, 409)
        XCTAssertNil(BareumDirection.error(viewing: viewing, switching: true))
        _ = try request("POST","/api/control-state", lane: .tailnet, extraHeaders: headers)
        XCTAssertEqual(ended.withLock { $0 }, ["192.0.2.10"])
    }

    func testRejectedBeforeHandlerAndClientIdentityChecks() async throws {
        verifiedProxy.withLock { $0 = true }
        await prepare(fixtureCode, require: false)
        XCTAssertEqual(try request("GET","/api/future",lane: .tailnet).status, 403)
        XCTAssertEqual(try request("GET","/api/sessions/fixture/future",lane: .tailnet).status, 403)
        XCTAssertEqual(try request("GET","/api/status",lane: .tailnet,extraHeaders: ["Tailscale-Funnel-Request: true"]).status, 403)
        XCTAssertEqual(try request("GET","/api/status",lane: .local).status, 403)
        verifiedProxy.withLock { $0 = false }
        XCTAssertEqual(try request("GET","/api/status",lane: .tailnet).status, 403)
        XCTAssertEqual(handlerCalls.withLock { $0 }, 0)
    }

    func testUpstreamAPIInventoryMatchesMatrix() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TailRemote")
        var paths = Set<String>()
        for name in ["Server", "HostController", "HostControllerRoutes", "ServerDirectAuth"] {
            let text = try String(contentsOf: source.appendingPathComponent(name + ".swift"), encoding: .utf8)
            for literal in text.components(separatedBy: "\"") where literal.hasPrefix("/api/") && literal != "/api/" {
                paths.insert(literal)
            }
        }
        let mapped = Set(routes.compactMap { _, path -> String? in
            guard path.hasPrefix("/api/"), path != "/api/future", path != BareumStatus.path else { return nil }
            for prefix in ["/api/sessions/", "/api/displays/"] where path.hasPrefix(prefix) { return prefix }
            return path.components(separatedBy: "?").first
        })
        XCTAssertEqual(paths, mapped)
    }
}
