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
                                      createUpload: { _, _, _, _, _, _ in throw PlatformError("fixture") }, downloadLookup: { _ in nil })
        server = instance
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
