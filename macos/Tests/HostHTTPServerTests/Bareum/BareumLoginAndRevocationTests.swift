import Foundation
import os
import XCTest
@testable import TailRemote

final class BareumLoginAndRevocationTests: XCTestCase {
    private let code = "A3K9M7"
    private let key = Data(repeating: 1, count: 32)
    private let calls = OSAllocatedUnfairLock(initialState: [String]())
    private let proxied = OSAllocatedUnfairLock(initialState: false)
    private let onDownload = OSAllocatedUnfairLock<(@Sendable () async -> Void)?>(initialState: nil)
    private var root: URL!
    private var upload: URL!
    private var server: HostHTTPServer!
    private var task: Task<Void, Error>!
    private var localPort: UInt16 = 0
    private var lanPort: UInt16 = 0

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try Data("<script></script>".utf8).write(to: root.appendingPathComponent("index.html"))
        try Data(repeating: 7, count: 300_000).write(to: root.appendingPathComponent("sample.bin"))
        let sample = root.appendingPathComponent("sample.bin")
        let target = root.appendingPathComponent("upload.bin")
        upload = target
        let instance = HostHTTPServer(
            webRoot: root, port: 0,
            handler: { [calls] request in
                calls.withLock { $0.append(request.path) }
                return try .json(["fixture": true])
            },
            createUpload: { _, _, _, _, _, _ in
                FileManager.default.createFile(atPath: target.path, contents: nil)
                return (target, try FileHandle(forWritingTo: target), "upload.bin", nil)
            },
            downloadLookup: { [onDownload] _ in
                if let action = onDownload.withLock({ $0 }) { await action() }
                return (sample, "sample.bin")
            },
            tailscaleProxyVerifier: { [proxied] _, _, _ in proxied.withLock { $0 } })
        server = instance
        task = Task { try await instance.run() }
        try await instance.waitUntilListening()
        localPort = await instance.listeningPort ?? 0
        await instance.setRemoteURL(URL(string: "https://host.example:7453")!)
        try await instance.configureDirect(.init(enabled: true, port: 0, token: code))
        lanPort = await instance.directBoundPort
        instance.bareum.install(.init())
        await instance.bareum.replace(code: code, key: key, require: true)
    }

    override func tearDown() async throws {
        await server?.stop()
        task?.cancel()
        _ = await task?.result
        try FileManager.default.removeItem(at: root)
    }

    private func head(_ method: String, _ path: String, lan: Bool, extra: [String], length: Int, host: String? = nil) -> String {
        let host = host ?? (lan ? "127.0.0.1:\(lanPort)" : "host.example:7453")
        var lines = ["\(method) \(path) HTTP/1.1", "Host: \(host)", "Content-Length: \(length)", "Connection: close"]
        if method != "GET" && !extra.contains(where: { $0.hasPrefix("Origin:") }) {
            lines.append("Origin: \(lan ? "http" : "https")://\(host)")
        }
        if !lan { lines.append("X-Forwarded-For: 192.0.2.10") }
        return (lines + extra).joined(separator: "\r\n") + "\r\n\r\n"
    }

    private func send(_ method: String, _ path: String, lan: Bool, extra: [String] = [], body: String = "",
                      host: String? = nil) throws -> WireResponse {
        proxied.withLock { $0 = !lan }
        let client = try TCPClient(port: lan ? lanPort : localPort)
        try client.write(head(method, path, lan: lan, extra: extra, length: body.utf8.count, host: host) + body)
        return try client.response(head: method == "HEAD")
    }

    private func login(lan: Bool) throws -> String {
        let reply = try send("GET", "/t/" + code, lan: lan)
        return "Cookie: " + (try XCTUnwrap(reply.headers["set-cookie"])).components(separatedBy: ";")[0]
    }

    private func form(_ value: String, lan: Bool, extra: [String] = []) throws -> WireResponse {
        try send("POST", "/api/auth", lan: lan, extra: extra, body: "{\"token\":\"\(value)\"}")
    }

    // MARK: 판단 순서

    func testValidCookiePassesWhateverElseHappensAtTheSameAddress() throws {
        for lan in [true, false] {
            let cookie = try login(lan: lan)
            for _ in 0..<6 { _ = try send("GET", "/t/x", lan: lan) }
            for _ in 0..<6 { _ = try form("x", lan: lan) }
            XCTAssertEqual(try form(code, lan: lan).status, 429)
            let reply = try send("GET", "/api/status", lan: lan, extra: [cookie])
            XCTAssertEqual(reply.status, 200)
            XCTAssertNil(reply.headers["set-cookie"])
            // 같은 이름의 틀린 쿠키가 앞에 있어도 맞는 쿠키를 찾는다.
            let name = lan ? BareumIdentity.lanCookieName : BareumIdentity.tailnetCookieName
            let both = "Cookie: \(name)=other; " + cookie.dropFirst("Cookie: ".count)
            XCTAssertEqual(try send("GET", "/api/status", lan: lan, extra: [both]).status, 200)
        }
    }

    // 로그인한 브라우저가 옛 링크를 열거나 다른 사이트에서 넘어와도 틀린 시도가 되지 않는다.
    func testSignedInBrowserOpeningALoginLinkIsNotAnAttempt() throws {
        for lan in [true, false] {
            let cookie = try login(lan: lan)
            for extra in [[], ["Sec-Fetch-Site: cross-site"]] {
                for _ in 0..<6 {
                    let reply = try send("GET", "/t/old", lan: lan, extra: extra + [cookie])
                    XCTAssertEqual(reply.status, 302)
                    XCTAssertTrue(reply.headers["set-cookie"]?.hasPrefix(cookie.dropFirst("Cookie: ".count)) == true)
                }
            }
            XCTAssertEqual(try form("old", lan: lan, extra: [cookie]).status, 200)
            for _ in 0..<5 { XCTAssertEqual(try form("x", lan: lan).status, 401) }
        }
    }

    func testRefusalsNeverTouchCookies() throws {
        for lan in [true, false] {
            let name = lan ? BareumIdentity.lanCookieName : BareumIdentity.tailnetCookieName
            var replies = [try send("GET", "/api/status", lan: lan, extra: ["Cookie: \(name)=stale"]),
                           try send("GET", "/", lan: lan, extra: ["Cookie: \(name)=stale"]),
                           try send("GET", "/t/x", lan: lan, extra: ["Sec-Fetch-Site: cross-site"])]
            for _ in 0..<7 { replies.append(try form("x", lan: lan, extra: ["Cookie: \(name)=stale"])) }
            XCTAssertEqual(replies.map(\.status), [401, 200, 403, 401, 401, 401, 401, 401, 429, 429])
            XCTAssertTrue(replies.allSatisfy { $0.headers["set-cookie"] == nil })
        }
    }

    func testOnlyLoginAttemptsAreCounted() throws {
        for lan in [true, false] {
            let name = lan ? BareumIdentity.lanCookieName : BareumIdentity.tailnetCookieName
            for _ in 0..<20 {
                XCTAssertEqual(try send("GET", "/api/status", lan: lan, extra: ["Cookie: \(name)=wrong"]).status, 401)
            }
            XCTAssertEqual(try form(code, lan: lan).status, 200)
        }
    }

    func testLoginsStartedByAnotherSiteAreRefusedWithoutBeingCounted() throws {
        let signs = [["Sec-Fetch-Site: cross-site"], ["Sec-Fetch-Site: same-site"], ["Origin: https://other.example"],
                     ["Origin: null"], ["Referer: http://other.example/page"], ["Referer: http://127.0.0.1.other.example/"]]
        for lan in [true, false] {
            for extra in signs {
                for value in ["x", code] {
                    for path in ["/t/" + value, "/?token=" + value] {
                        let reply = try send("GET", path, lan: lan, extra: extra)
                        XCTAssertEqual(reply.status, 403, "\(extra)")
                        XCTAssertNil(reply.headers["set-cookie"])
                    }
                }
            }
            XCTAssertEqual(try form("x", lan: lan, extra: ["Origin: https://other.example"]).status, 403)
            // 위 요청이 하나라도 세어졌다면 다섯 번을 채우기 전에 막힌다.
            for _ in 0..<5 { XCTAssertEqual(try form("x", lan: lan).status, 401) }
            XCTAssertEqual(try form(code, lan: lan).status, 429)
        }
    }

    func testDirectlyOpenedLinksStillSignIn() throws {
        for lan in [true, false] {
            let own = lan ? "http://127.0.0.1:\(lanPort)" : "https://host.example:7453"
            for extra in [[], ["Sec-Fetch-Site: none"], ["Sec-Fetch-Site: same-origin", "Referer: \(own)/"], ["Referer: \(own)"]] {
                let reply = try send("GET", "/t/" + code, lan: lan, extra: extra)
                XCTAssertEqual(reply.status, 302, "\(extra)")
                XCTAssertNotNil(reply.headers["set-cookie"])
            }
        }
    }

    // LAN 에서는 브라우저가 출처를 알려 주지 않을 수 있다. 그런 링크만으로 입력 칸을 막지 못해야 한다.
    func testUnidentifiedLinksCannotUseUpTheForm() throws {
        for _ in 0..<20 { _ = try send("GET", "/t/x", lan: true) }
        XCTAssertEqual(try send("GET", "/t/" + code, lan: true).status, 429)
        XCTAssertEqual(try form("x", lan: true).status, 401)
        XCTAssertEqual(try form(code, lan: true).status, 200)
    }

    func testGuessingLimitsAreNotWeakerThanFivePerMinute() async {
        let gate = server.bareum
        func guess(_ ip: String, _ source: BareumLogin.Source, at now: TimeInterval) -> Bool {
            if case .rejected = gate.check(lane: .lan, ip: ip, login: .init(code: "x", source: source), cookies: [], now: now) { return true }
            return false
        }
        // 60초에 실제로 비교되는 횟수다. 링크와 입력 칸을 섞어도 합이 다섯을 넘지 않는다.
        XCTAssertEqual((0..<50).filter { guess("a", $0 % 2 == 0 ? .link : .form, at: 1) }.count, 5)
        XCTAssertEqual((0..<50).filter { _ in guess("b", .link, at: 1) }.count, 3)
        // 주소를 바꿔 가며 자리를 모두 채워도 나머지 주소는 한 자리를 함께 쓴다.
        await gate.replace(code: "B4M8N6", key: key, require: true)
        let total = (0..<1000).reduce(0) { sum, i in sum + (0..<8).filter { _ in guess("ip\(i)", .form, at: 2) }.count }
        XCTAssertEqual(total, (BareumGateState.trackedPeers + 1) * BareumGateState.failureLimit)
        XCTAssertTrue(guess("late", .form, at: 63), "60초가 지나면 자리를 비운다")
    }

    func testLANAcceptsOnlyThisMacsAddressesAndNames() throws {
        for host in ["attacker.example", "attacker.example:\(lanPort)", "0.0.0.0:\(lanPort)", "192.0.2.77:\(lanPort)", "127.0.0.1.attacker.example"] {
            let reply = try send("GET", "/t/" + code, lan: true, host: host)
            XCTAssertEqual(reply.status, 403, host)
            XCTAssertNil(reply.headers["set-cookie"])
            XCTAssertEqual(try send("GET", "/", lan: true, host: host).status, 403, host)
        }
        for host in ["127.0.0.1", "localhost:\(lanPort)", "HOST.example:\(lanPort)", "host:\(lanPort)", "[::1]:\(lanPort)"] {
            XCTAssertEqual(try send("GET", "/t/" + code, lan: true, host: host).status, 302, host)
        }
    }

    func testOwnHostUsesRealInterfacesAndNames() {
        for interface in DirectNetwork.interfaces() {
            XCTAssertTrue(BareumOwnHost.matches("\(interface.address):7454", tailnetURL: nil))
        }
        for name in BareumOwnHost.localNames() {
            XCTAssertTrue(BareumOwnHost.matches(name.uppercased() + ".:7454", tailnetURL: nil))
            XCTAssertFalse(BareumOwnHost.matches(name + ".other.example:7454", tailnetURL: nil))
        }
        XCTAssertFalse(BareumOwnHost.matches("", tailnetURL: nil))
        XCTAssertFalse(BareumOwnHost.matches("host:7454", tailnetURL: nil))
    }

    // MARK: 세대 번호

    func testTurningTheRequirementBackOnEndsOldCookies() async throws {
        for lan in [true, false] {
            let cookie = try login(lan: lan)
            await server.bareum.replace(code: code, key: key, require: false)
            XCTAssertEqual(try send("GET", "/api/status", lan: lan, extra: [cookie]).status, 200)
            await server.bareum.replace(code: code, key: key, require: true)
            XCTAssertEqual(try send("GET", "/api/status", lan: lan, extra: [cookie]).status, 401)
            XCTAssertEqual(try send("GET", "/api/status", lan: lan, extra: [try login(lan: lan)]).status, 200)
        }
    }

    // 본문을 기다리던 요청은 코드가 바뀌거나 요구가 다시 켜지면 처리기에 닿지 않는다.
    func testRequestWaitingForItsBodyIsNotExecutedAfterRevocation() async throws {
        for lan in [true, false] {
            for rotate in [true, false] {
                await server.bareum.replace(code: code, key: key, require: true)
                let cookie = try login(lan: lan)
                if !rotate { await server.bareum.replace(code: code, key: key, require: false) }
                let body = #"{"text":"x"}"#
                let client = try TCPClient(port: lan ? lanPort : localPort)
                try client.write(head("POST", "/api/clipboard", lan: lan, extra: [cookie], length: body.utf8.count))
                try await Task.sleep(for: .milliseconds(200))
                await server.bareum.replace(code: rotate ? "B4M8N6" : code, key: key, require: true)
                try client.write(body)
                let reply = try client.response()
                XCTAssertEqual(reply.status, 401, "lan \(lan) rotate \(rotate)")
                XCTAssertEqual(reply.json["authRequired"] as? Bool, true)
            }
        }
        XCTAssertEqual(calls.withLock { $0 }, [])
    }

    func testUploadStopsAtTheNextChunkAfterRevocation() async throws {
        let cookie = try login(lan: true)
        let client = try TCPClient(port: lanPort)
        let chunk = Data(repeating: 5, count: 100_000)
        try client.write(head("POST", "/api/files/upload", lan: true, extra: [cookie, "X-Filename: upload.bin"], length: chunk.count * 2))
        try client.write(chunk)
        for _ in 0..<100 where ((try? Data(contentsOf: upload).count) ?? 0) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThan(try Data(contentsOf: upload).count, 0, "첫 조각은 받았다")
        await server.bareum.replace(code: "B4M8N6", key: key, require: true)
        try client.write(chunk)
        XCTAssertEqual(try client.response().status, 401)
        XCTAssertFalse(FileManager.default.fileExists(atPath: upload.path), "받다 만 파일을 남기지 않는다")
    }

    // 명세의 예외: 이미 보내기로 한 파일 한 건은 끝까지 간다. 다음 요청부터 막힌다.
    func testFileAlreadyBeingSentFinishesAndTheNextRequestIsRefused() async throws {
        let gate = server.bareum
        let cookie = try login(lan: true)
        onDownload.withLock { $0 = { [code, key] in await gate.replace(code: code == "A3K9M7" ? "B4M8N6" : code, key: key, require: true) } }
        let reply = try send("GET", "/api/files/download?token=one", lan: true, extra: [cookie])
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.body.count, 300_000)
        XCTAssertEqual(try send("GET", "/api/files/download?token=one", lan: true, extra: [cookie]).status, 401)
    }

    // 주 스레드에서 처리기가 시작하는 순간에도 다시 본다.
    @MainActor
    func testHostHandlerRefusesARevokedAdmission() async {
        let host = HostController()
        let request = HostRequest(method: "GET", path: "/api/sessions/none/stats", body: Data(), local: false, direct: true,
                                  directToken: "", clientIP: "192.0.2.10", hostHeader: nil)
        let plain = await host.handle(request)
        XCTAssertEqual(plain.status, 404)
        for (current, status) in [(true, 404), (false, 401)] {
            let reply = await BareumAdmission.$isCurrent.withValue(.init { current }) { await host.handle(request) }
            XCTAssertEqual(reply.status, status)
        }
    }

    func testGenerationRulesAndCookieScope() {
        let start = BareumCredentials(code: code, key: key, generation: 4, openTailnet: nil, tailnetEnabled: true).connected(to: "home.example")
        XCTAssertEqual(start.replacing(code: code).generation, 4)
        XCTAssertEqual(start.replacing(code: "B4M8N6").generation, 5)
        XCTAssertEqual(start.requiringCode().generation, 4)
        let open = start.openingConnectedTailnet()
        XCTAssertEqual(open?.generation, 4)
        XCTAssertEqual(open?.requiresCode, false)
        XCTAssertEqual(open?.requiringCode().generation, 5)
        let returned = start.replacing(code: "B4M8N6").replacing(code: code)
        XCTAssertNotEqual(BareumLane.lan.digest(start), BareumLane.lan.digest(returned), "같은 코드로 돌아와도 옛 쿠키는 끝난다")
        XCTAssertNotEqual(BareumLane.lan.digest(start), BareumLane.tailnet.digest(start))
    }
}
