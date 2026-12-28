import AppKit
import Foundation
import os
import XCTest
@testable import TailRemote

// HTTP 요청부터 MediaEngine 의 실제 세션까지 운영과 같은 객체를 잇는다. 게시와 광고는 하지 않는다.
@MainActor
final class BareumRealSessionTests: XCTestCase {
    private var dir: URL!
    private var host: HostController!
    private var server: HostHTTPServer!
    private var monitor: BareumStatusMonitor!
    private var access: BareumAccess!
    private var task: Task<Void, Error>!
    private let viewerIP = "192.0.2.10"
    private let home = URL(string: "https://host.home.example:7453")!

    private let sdp = [
        "v=0", "o=- 123456789 2 IN IP4 127.0.0.1", "s=-", "t=0 0", "a=group:BUNDLE 0 1",
        "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0", "a=rtcp:9 IN IP4 0.0.0.0",
        "a=candidate:1 1 udp 2122260223 127.0.0.1 54321 typ host generation 0",
        "a=ice-ufrag:remufrag", "a=ice-pwd:remotepassword1234567890",
        "a=fingerprint:sha-256 11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00",
        "a=setup:actpass", "a=mid:0", "a=recvonly", "a=rtcp-mux", "a=rtpmap:102 H264/90000",
        "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
        "m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "c=IN IP4 0.0.0.0", "a=mid:1", "a=sctp-port:5000", ""
    ].joined(separator: "\r\n")

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let controller = HostController(displays: PlatformDisplays(settingsURL: dir.appendingPathComponent("displays.json")))
        controller.directConfig = DirectNetworkConfig(enabled: true, port: 0)
        host = controller
        let instance = HostHTTPServer(webRoot: dir, port: 0, handler: { await controller.handle($0) },
                                      createUpload: { _, _, _, _, _, _ in throw PlatformError("fixture") }, downloadLookup: { _ in nil },
                                      tailscaleProxyVerifier: { ip, _, _ in TailscaleProxyPeer.isLoopbackIP(ip) })
        server = instance
        controller.bareumLANListener = instance.bareumLANListener
        monitor = BareumStatusMonitor()
        access = BareumAccess(host: controller, gate: instance.bareum, url: dir.appendingPathComponent("settings.json"), monitor: monitor)
        controller.onDirectConfigChanged = { config, done in
            Task {
                do { try await instance.configureDirect(config); await MainActor.run { done(nil) } }
                catch { await MainActor.run { done(error) } }
            }
        }
    }

    override func tearDown() async throws {
        host.media.endViewers(address: viewerIP)
        host.media.endDirectViewers()
        await server.stop()
        _ = await task?.result
        try FileManager.default.removeItem(at: dir)
    }

    private func serve() {
        let instance = server!
        monitor.setServer(.starting)
        task = Task { try await instance.bareumRun() }
    }

    private func send(_ method: String, _ path: String, cookie: String = "", body: Data = Data()) async throws -> WireResponse {
        let port = await server.directBoundPort
        return try await Task.detached {
            let client = try TCPClient(port: port)
            try client.write("\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nOrigin: http://127.0.0.1:\(port)\r\n" +
                             "Cookie: \(cookie)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n")
            try client.write(body)
            return try client.response()
        }.value
    }

    private func signIn() async throws -> String {
        let reply = try await send("GET", "/t/" + host.directConfig.token)
        return try XCTUnwrap(reply.headers["set-cookie"]).components(separatedBy: ";")[0]
    }

    private func offerBody() throws -> Data {
        guard let display = host.displays.list().first?["id"] as? String else { throw XCTSkip("화면이 없어 실제 세션을 만들 수 없습니다.") }
        return try JSONSerialization.data(withJSONObject: ["sdp": sdp, "displayID": display, "fps": 60, "audio": false,
                                                           "showCursor": false, "clientId": "fixture-device"])
    }

    // 게시는 관문이 준비되고 서버가 답할 때만 시작한다.
    func testStartPreparesTheGateBeforeTheServerCountsAsListening() async throws {
        XCTAssertFalse(access.mayPublish)
        serve()
        let gate = server.bareum
        var readyWhenListening: [Bool] = []
        let observer = NotificationCenter.default.addObserver(forName: BareumStatusMonitor.didChange, object: monitor, queue: nil) { [monitor] _ in
            MainActor.assumeIsolated { if monitor?.current.server == .listening { readyWhenListening.append(gate.ready) } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        XCTAssertFalse(access.mayPublish)
        let started = try await access.start(server)
        XCTAssertTrue(started && access.mayPublish)
        XCTAssertEqual(readyWhenListening.first, true)
        XCTAssertFalse(monitor.current.remoteBlocked)
        let again = try await access.start(server)
        XCTAssertFalse(again, "이미 시작한 서버를 다시 시작하지 않는다")
    }

    func testLANPortChangeFailureKeepsTheOldListenerAndItsShareURLs() async throws {
        serve()
        _ = try await access.start(server)
        let old = try XCTUnwrap(host.bareumLANListener.port)
        let occupied = await server.listeningPort
        let port = try XCTUnwrap(occupied)
        let result = await withCheckedContinuation { cont in
            host.updateDirect(port: port) { cont.resume(returning: $0) }
        }
        if case .success = result { XCTFail("이미 열린 포트로 이동했습니다") }
        XCTAssertTrue(host.bareumPortChangeFailed)
        XCTAssertEqual(host.bareumLANListener.port, old)

        let response = try await send("GET", "/")
        XCTAssertNotEqual(response.status, 503)
        let model = UITestHarness.model(host)
        model.directInterfaces = [.init(name: "en0", address: "192.0.2.4", label: "LAN")]
        let share = try XCTUnwrap(model.directShareURL)
        XCTAssertEqual(URL(string: share)?.port, Int(old))
        await server.stop()
        model.refreshLocal()
        XCTAssertNil(host.bareumLANListener.port)
        XCTAssertNil(model.directShareURL)
    }

    func testViewerDeleteRefreshesWindowAndMenuCountWithoutPolling() async throws {
        _ = NSApplication.shared
        host.media.skipCaptureForTesting = true
        serve()
        _ = try await access.start(server)
        let model = UITestHarness.model(host)
        let controller = HubViewController(model: model, bareumStatusOverride: monitor.current)
        _ = controller.view
        let menus = BareumMenus(host: host, show: {}, update: {}, connect: {})
        let button = NSButton()
        var counts: [Int] = []
        access.refresh = {
            _ = menus.refreshStatusSurfaces(model: model, button: button, status: self.monitor.current)
            counts.append(model.makeState().bareumConnections.count)
        }
        defer { access.refresh = {} }
        let cookie = try await signIn()
        let reply = try await send("POST", "/api/offer", cookie: cookie, body: try offerBody())
        XCTAssertEqual(reply.status, 200)
        let id = try XCTUnwrap(reply.json["sessionID"] as? String)
        XCTAssertEqual(model.makeState().connections, 1)
        XCTAssertFalse(controller.chrome.bar.sessions.isHidden)
        XCTAssertEqual(button.title, menus.line(monitor.current).countTitle)

        let response = try await send("DELETE", "/api/sessions/" + id, cookie: cookie)
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(counts, [1, 0])
        XCTAssertEqual(model.makeState().connections, 0)
        XCTAssertTrue(controller.chrome.bar.sessions.isHidden)
        XCTAssertEqual(button.title, "")
        XCTAssertNil(controller.view.window)
    }

    func testCodeChangeClosesRegisteredAndUntrackedRealSessions() async throws {
        serve()
        _ = try await access.start(server)
        let body = try offerBody()
        let reply = try await send("POST", "/api/offer", cookie: try await signIn(), body: body)
        XCTAssertEqual(reply.status, 200)
        let id = try XCTUnwrap(reply.json["sessionID"] as? String)
        XCTAssertEqual(server.bareum.sessions.map(\.id), [id])
        XCTAssertEqual(host.media.sessionCount, 1)
        var rotated = await withCheckedContinuation { cont in access.rotate { cont.resume(returning: $0) } }
        XCTAssertTrue(rotated)
        XCTAssertEqual(host.media.sessionCount, 0, "장부의 세션이 실제로 닫힌다")

        // 관문을 거치지 않은 세션은 장부에 없다. 남은 세션을 대조해 닫아야 한다.
        let stray = await host.handle(HostRequest(method: "POST", path: "/api/offer", body: body, local: false, direct: true,
                                                  directToken: host.directConfig.token, clientIP: "203.0.113.5", hostHeader: nil))
        XCTAssertEqual(stray.status, 200)
        XCTAssertEqual(host.media.sessionCount, 1)
        XCTAssertTrue(server.bareum.sessions.isEmpty)
        rotated = await withCheckedContinuation { cont in access.rotate { cont.resume(returning: $0) } }
        XCTAssertTrue(rotated)
        for _ in 0..<100 where host.media.sessionCount != 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(host.media.sessionCount, 0)
    }

    // 테일넷 정보는 메모리에서만 제공한다. 상대 URL 이 없어 제어 방향을 묻는 통신도 없다.
    private func startOpenTailnet() async throws {
        host.directConfig.enabled = false
        host.media.skipCaptureForTesting = true
        let viewer = try XCTUnwrap(TSAccess.Node(dictionary: [
            "ID": "fixture", "DNSName": "", "OS": "iOS", "Online": true, "TailscaleIPs": [viewerIP]
        ]))
        host.access = TSAccess(url: home, addresses: ["127.0.0.1"], peers: [viewer])
        serve()
        _ = try await access.start(server)
        access.tailnetConnected(home)
        await server.setRemoteURL(home)
        try access.setRequired(false)
    }

    private func offerWithoutCookie(at url: URL) async throws -> WireResponse {
        let bound = await server.listeningPort
        let port = try XCTUnwrap(bound)
        let body = try offerBody()
        let authority = try XCTUnwrap(url.host) + ":" + String(try XCTUnwrap(url.port))
        return try await Task.detached { [viewerIP] in
            let client = try TCPClient(port: port)
            try client.write("POST /api/offer HTTP/1.1\r\nHost: \(authority)\r\nOrigin: \(url.absoluteString)\r\n" +
                             "X-Forwarded-For: \(viewerIP)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n")
            try client.write(body)
            return try client.response()
        }.value
    }

    private func openTailnetSession() async throws {
        try await startOpenTailnet()
        let reply = try await offerWithoutCookie(at: home)
        XCTAssertEqual(reply.status, 200)
        let id = try XCTUnwrap(reply.json["sessionID"] as? String)
        XCTAssertEqual(server.bareum.sessions.map(\.id), [id])
        XCTAssertEqual(host.media.sessionAccess(sessionID: id, callerIP: viewerIP, direct: false), .allowed)
        XCTAssertEqual(host.media.sessionCount, 1)
    }

    private func assertTailnetSessionClosed(at url: URL) async throws {
        XCTAssertTrue(server.bareum.sessions.isEmpty)
        XCTAssertEqual(host.media.sessionCount, 0)
        let reply = try await offerWithoutCookie(at: url)
        XCTAssertEqual(reply.status, 401)
        XCTAssertTrue(reply.json["authRequired"] as? Bool == true)
    }

    func testRotationDuringMediaAnswerClosesThePendingSession() async throws {
        try await startOpenTailnet()
        let rotated = expectation(description: "협상 중 코드 변경")
        let access = try XCTUnwrap(self.access)
        let gate = server.bareum
        let previous = host.media.onSessionCountChanged
        defer { host.media.onSessionCountChanged = previous }
        // MediaEngine 이 세션을 만들었지만 관문에는 아직 등록하지 않은 순간에 바꾼다.
        host.media.onSessionCountChanged = { count in
            previous?(count)
            guard count == 1 else { return }
            XCTAssertTrue(gate.sessions.isEmpty)
            access.rotate { success in
                XCTAssertTrue(success)
                rotated.fulfill()
            }
        }
        let reply = try await offerWithoutCookie(at: home)
        await fulfillment(of: [rotated], timeout: 3)
        XCTAssertEqual(reply.status, 503)
        XCTAssertEqual(reply.headers["retry-after"], "1")
        XCTAssertNil(reply.json["sessionID"])
        XCTAssertTrue(server.bareum.sessions.isEmpty)
        XCTAssertEqual(host.media.sessionCount, 0)
    }

    func testRequiringCodeClosesOpenTailnetSession() async throws {
        try await openTailnetSession()
        try access.setRequired(true)
        try await assertTailnetSessionClosed(at: home)
    }

    func testSwitchingTailnetsClosesOpenTailnetSession() async throws {
        try await openTailnetSession()
        access.tailnetConnected(home)
        XCTAssertEqual(host.media.sessionCount, 1)
        let office = try XCTUnwrap(URL(string: "https://host.office.example:7453"))
        access.tailnetConnected(office)
        await server.setRemoteURL(office)
        try await assertTailnetSessionClosed(at: office)
    }

    // MARK: 종료할 때와 다시 켤 때의 게시

    // 연결된 화면이 있어도 세션과 관문을 먼저 닫고 게시를 지운다. 주 스레드가 막혀 있어도 끝난다.
    func testQuitWithAnOpenRealSessionClosesItAndRemovesTheRoute() async throws {
        serve()
        _ = try await access.start(server)
        let cookie = try await signIn()
        let reply = try await send("POST", "/api/offer", cookie: cookie, body: try offerBody())
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(host.media.sessionCount, 1)
        let mock = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591")
        let gate = server.bareum
        access.serveTurn = BareumServeTurn() // 공유하는 것을 끝내면 뒤 시험이 게시하지 못한다
        access.removeRoute = { deadline in
            XCTAssertTrue(gate.closed && gate.sessions.isEmpty)
            return BareumServeRoute.remove(until: deadline, candidates: [mock.path])
        }
        let started = ContinuousClock.now
        XCTAssertEqual(access.quit(), .removed)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5))
        XCTAssertEqual(host.media.sessionCount, 0)
        XCTAssertFalse(access.mayPublish || access.maySync)
        XCTAssertEqual(try mock.config(), BareumMockTailscale.without)

        // 저장된 값은 바뀌지 않는다. 다시 켜면 같은 코드와 같은 쿠키로 게시할 수 있다.
        let again = BareumGateState()
        let next = BareumAccess(host: HostController(), gate: again, url: access.url, monitor: BareumStatusMonitor())
        XCTAssertFalse(next.needsReview)
        XCTAssertEqual(BareumSettings.credentials(in: SettingsStore.readDictionary(from: access.url)).generation, gate.credentials.generation)
        XCTAssertTrue(BareumSettings.credentials(in: SettingsStore.readDictionary(from: access.url)).tailnetEnabled)
    }

    // 포트를 열지 못한 둘째 앱이 끝나면서 첫 앱의 게시를 지우면 안 된다.
    func testInstanceThatNeverListenedLeavesTheRouteAlone() {
        access.removeRoute = { _ in XCTFail("이 앱의 게시가 아니다"); return .removed }
        XCTAssertNil(access.quit())
    }

    // 충돌로 남은 게시를 저장된 값에 따라 지운다. 설정을 읽지 못하면 접속을 닫으므로 게시도 지운다.
    func testLeftRouteIsRemovedAtLaunchWhenAccessIsOffOrUnreadable() async throws {
        serve()
        _ = try await access.start(server)
        try access.setTailnetEnabled(false)
        XCTAssertTrue(access.maySync)
        let mock = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591")
        let remove: @Sendable () -> BareumServeRoute.Removal = { BareumServeRoute.remove(candidates: [mock.path]) }
        let off = await access.withdrawIfTailnetOff(server, remove: remove)
        XCTAssertEqual(off, true)
        XCTAssertEqual(try mock.config(), BareumMockTailscale.without)

        let broken = dir.appendingPathComponent("broken.json")
        try Data("broken".utf8).write(to: broken)
        let left = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591")
        monitor.setServer(.starting)
        let unread = BareumAccess(host: host, gate: BareumGateState(), url: broken, monitor: monitor)
        XCTAssertTrue(unread.needsReview)
        XCTAssertFalse(unread.maySync, "포트를 열기 전에는 지우지 않는다")
        let started = try await unread.start(server)
        XCTAssertTrue(started && unread.maySync)
        XCTAssertFalse(unread.mayPublish)
        let withdrawn = await unread.withdrawIfTailnetOff(server, remove: remove)
        XCTAssertEqual(withdrawn, true)
        XCTAssertEqual(try left.config(), BareumMockTailscale.without)
    }

    // MARK: 10 — 로컬 서버가 끝나면 LAN 과 관문도 닫힌다

    func testLocalServerEndClosesLANGateAndSessions() async throws {
        let instance = server!
        monitor.setServer(.starting)
        task = Task { try await instance.run() }
        _ = try await access.start(server)
        let kicked = OSAllocatedUnfairLock(initialState: [String]())
        server.bareum.install(.init(kick: { id in kicked.withLock { $0.append(id) } }))
        let cookie = try await signIn()
        guard case .allowed(let admission) = server.bareum.check(lane: .lan, ip: "p", login: nil, cookie: String(cookie.split(separator: "=")[1])) else { return XCTFail() }
        XCTAssertTrue(server.bareum.complete(admission, session: BareumSession(id: "open", lane: .lan, ip: "p")))
        let port = await server.directBoundPort
        XCTAssertNotEqual(port, 0)
        try await server.bareumRun(serving: {}) // 로컬 서버가 막 끝난 순간과 같다
        let after = await server.directBoundPort
        XCTAssertEqual(after, 0)
        XCTAssertThrowsError(try TCPClient(port: port))
        XCTAssertTrue(server.bareum.closed)
        XCTAssertFalse(server.bareum.ready || access.mayPublish)
        XCTAssertEqual(kicked.withLock { $0 }, ["open"])

        // 멈춘 뒤에 설정을 바꿔도 LAN 이 다시 열리지 않는다.
        for rotate in [true, false] {
            let failed = await withCheckedContinuation { cont in
                host.updateDirect(enabled: true, rotateToken: rotate) { if case .failure = $0 { cont.resume(returning: true) } else { cont.resume(returning: false) } }
            }
            XCTAssertTrue(failed)
        }
        let reopened = await server.directBoundPort
        XCTAssertEqual(reopened, 0)
        XCTAssertThrowsError(try access.setRequired(true))
    }

    func testFailedLocalServerNeverLeavesLANOpen() async throws {
        let busy = HostHTTPServer(webRoot: dir, port: 0, handler: { _ in try .json([:]) },
                                  createUpload: { _, _, _, _, _, _ in throw PlatformError("fixture") }, downloadLookup: { _ in nil })
        let first = Task { try await busy.run() }
        try await busy.waitUntilListening()
        let used = await busy.listeningPort ?? 0
        let second = HostHTTPServer(webRoot: dir, port: used, handler: { _ in try .json([:]) },
                                    createUpload: { _, _, _, _, _, _ in throw PlatformError("fixture") }, downloadLookup: { _ in nil })
        try await second.configureDirect(.init(enabled: true, port: 0, token: "A3K9M7"))
        do { try await second.bareumRun(); XCTFail("같은 포트를 열었다") } catch {}
        let lan = await second.directBoundPort
        XCTAssertEqual(lan, 0)
        XCTAssertTrue(second.bareum.closed)
        await busy.stop()
        _ = await first.result
    }
}

extension BareumRealSessionTests {
    // 실제 처리기에 같은 로컬 머리말을 보내도 원격 응답에는 코드와 공유 링크가 없어야 한다.
    func testRemoteStatusNeverIncludesLocalCode() async throws {
        serve()
        _ = try await access.start(server)
        let code = host.directConfig.token
        XCTAssertFalse(code.isEmpty)
        let local = await host.handle(HostRequest(method: "GET", path: "/api/status", body: Data(),
                                                   local: true, direct: false, directToken: nil, clientIP: nil, hostHeader: nil))
        XCTAssertTrue(local.body.range(of: Data(code.utf8)) != nil)
        await server.setRemoteURL(home)
        access.tailnetConnected(home)
        let bound = await server.listeningPort
        let port = try XCTUnwrap(bound)
        let directPort = await server.directBoundPort
        let key = server.localKey
        let authority = try XCTUnwrap(home.host) + ":" + String(try XCTUnwrap(home.port))
        for lan in [true, false] {
            let target = lan ? directPort : port
            let name = lan ? "127.0.0.1:\(target)" : authority
            let forwarded = lan ? "" : "X-Forwarded-For: \(viewerIP)\r\n"
            func get(_ path: String, cookie: String = "") async throws -> WireResponse {
                try await Task.detached {
                    let client = try TCPClient(port: target)
                    try client.write("GET \(path) HTTP/1.1\r\nHost: \(name)\r\n\(forwarded)" +
                                     "\(LocalKeyStore.headerName): \(key)\r\nCookie: \(cookie)\r\nConnection: close\r\n\r\n")
                    return try client.response()
                }.value
            }
            let beforeLogin = try await get("/api/status")
            XCTAssertNotEqual(beforeLogin.status, 200)
            XCTAssertNil(beforeLogin.body.range(of: Data(code.utf8)))
            let login = try await get("/t/" + code)
            XCTAssertNil(login.body.range(of: Data(code.utf8)))
            XCTAssertFalse(login.headers.values.contains { $0.contains(code) })
            let cookie = try XCTUnwrap(login.headers["set-cookie"]).components(separatedBy: ";")[0]
            let remote = try await get("/api/status", cookie: cookie)
            XCTAssertEqual(remote.status, 200)
            XCTAssertEqual(remote.json["localSettings"] as? Bool, false)
            XCTAssertNil(remote.body.range(of: Data(code.utf8)))
            let direct = try XCTUnwrap(remote.json["direct"] as? [String: Any])
            XCTAssertNil(direct["token"])
            XCTAssertNil(direct["urls"])
            for address in direct["addresses"] as? [[String: Any]] ?? [] {
                XCTAssertNil(address["shareUrl"])
                XCTAssertNil(address["qrUrl"])
            }
            let blocked = try await get(BareumStatus.path, cookie: cookie)
            XCTAssertEqual(blocked.status, 403)
            if !lan {
                try access.setRequired(false)
                let open = try await get("/api/status")
                XCTAssertEqual(open.status, 200)
                XCTAssertNil(open.body.range(of: Data(code.utf8)))
            }
        }
    }
}
