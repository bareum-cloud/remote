import os
import XCTest
@testable import TailRemote

final class BareumServeRouteTests: XCTestCase {
    private var dir: URL!
    private let own = #"{"TCP":{"7453":{"HTTPS":true}},"Web":{"host.example:7453":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:17591"}}}}}"#

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    // 설정 파일을 가진 모의 명령이다. off 를 받으면 그 파일을 비운다.
    private func tailscale(_ config: String?, offWorks: Bool = true) throws -> String {
        let state = dir.appendingPathComponent("serve.json")
        try Data((config ?? "").utf8).write(to: state)
        let log = dir.appendingPathComponent("log")
        try Data().write(to: log)
        let script = dir.appendingPathComponent("tailscale")
        try Data("""
        #!/bin/sh
        printf '%s\\n' "$*" >> "\(log.path)"
        case "$*" in
          "serve status --json") \(config == nil ? "exit 1" : "cat \"\(state.path)\"") ;;
          "serve --https=7453 off") \(offWorks ? "printf '{}' > \"\(state.path)\"" : ":") ;;
          *) exit 9 ;;
        esac
        """.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }

    private func log() throws -> [String] {
        try String(contentsOf: dir.appendingPathComponent("log"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    func testRemovesOnlyOurRouteAndChecksTheResult() throws {
        XCTAssertEqual(BareumServeRoute.remove(candidates: [try tailscale(own)]), .removed)
        XCTAssertEqual(try log(), ["serve status --json", "serve --https=7453 off", "serve status --json"])
        XCTAssertEqual(BareumServeRoute.remove(candidates: [try tailscale(own, offWorks: false)]), .failed)
        let withOriginal = own.replacingOccurrences(of: #""TCP":{"#, with: #""TCP":{"7443":{"HTTPS":true},"#)
            .replacingOccurrences(of: #""Web":{"#, with: #""Web":{"host.example:7443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:17581"}}},"#)
        XCTAssertEqual(BareumServeRoute.state(from: Data(withOriginal.utf8)), .ours)
    }

    func testLeavesOtherTargetsAlone() throws {
        let others = [
            own.replacingOccurrences(of: "17591", with: "17581"),
            own.replacingOccurrences(of: "127.0.0.1", with: "192.0.2.4"),
            own.replacingOccurrences(of: #""/":"#, with: #""/other":{"Proxy":"http://127.0.0.1:9000"},"/":"#),
            #"{"TCP":{"7453":{"TCPForward":"127.0.0.1:17591"}}}"#,
        ]
        for config in others {
            XCTAssertEqual(BareumServeRoute.remove(candidates: [try tailscale(config)]), .other)
            XCTAssertEqual(try log(), ["serve status --json"])
        }
        for config in ["{}", "null", #"{"TCP":{"7443":{"HTTPS":true}},"Web":{"host.example:7443":{"Handlers":{}}}}"#] {
            XCTAssertEqual(BareumServeRoute.remove(candidates: [try tailscale(config)]), .absent)
            XCTAssertEqual(try log(), ["serve status --json"])
        }
    }

    func testUnknownStateIsAFailureAndMissingTailscaleIsNot() throws {
        for config in [nil, "", "[]", "broken"] {
            XCTAssertEqual(BareumServeRoute.remove(candidates: [try tailscale(config)]), .failed)
        }
        XCTAssertEqual(BareumServeRoute.remove(candidates: [dir.appendingPathComponent("none").path]), .absent)
        let untrusted = try tailscale(own)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: untrusted)
        XCTAssertEqual(BareumServeRoute.remove(candidates: [untrusted]), .failed)
        XCTAssertEqual(try log(), [])
    }

    func testCommandRefusesWhileRunningAndReportsFailure() {
        for (result, code) in [(BareumServeRoute.Removal.removed, Int32(0)), (.absent, 0), (.other, 0), (.failed, 1)] {
            var output = [String]()
            XCTAssertEqual(BareumServeRoute.command(running: false, remove: { result }, emit: { output.append($0) }), code)
            XCTAssertEqual(output, [result.message(korean: false)])
        }
        XCTAssertEqual(BareumServeRoute.command(running: true, remove: { XCTFail(); return .removed }, emit: { _ in }), 1)
    }

    // 창에서 끄면 관문이 먼저 닫히고, 같은 함수로 게시를 지우고, 다시 켜도 꺼진 값이 남는다.
    @MainActor
    func testTurningTailnetOffClosesTheLaneAndRemovesTheRoute() async throws {
        let url = dir.appendingPathComponent("settings.json")
        let host = HostController()
        host.directConfig = DirectNetworkConfig(enabled: false)
        let monitor = BareumStatusMonitor()
        let server = HostHTTPServer(webRoot: dir, port: 0, handler: { _ in try .json([:]) },
                                    createUpload: { _, _, _, _, _, _ in throw PlatformError("fixture") }, downloadLookup: { _ in nil })
        let gate = server.bareum
        let access = BareumAccess(host: host, gate: gate, url: url, monitor: monitor)
        try await access.bootstrap()
        let kicked = OSAllocatedUnfairLock(initialState: [String]())
        gate.install(.init(kick: { id in kicked.withLock { $0.append(id) } }))
        var admissions: [BareumLane: BareumGateState.Admission] = [:]
        for lane in [BareumLane.lan, .tailnet] {
            guard case .allowed(let admission) = gate.check(lane: lane, ip: "p", login: nil, cookie: lane.digest(gate.credentials)) else { return XCTFail() }
            admissions[lane] = admission
            XCTAssertTrue(gate.complete(admission, session: BareumSession(id: lane.rawValue, lane: lane, ip: "p")))
        }
        host.access = TSAccess(url: URL(string: "https://host.example:7453")!, addresses: ["192.0.2.1"], peers: [])
        await server.setRemoteURL(host.access?.url)
        let mock = try tailscale(own)
        let remove: @Sendable () -> BareumServeRoute.Removal = { BareumServeRoute.remove(candidates: [mock]) }
        let untouched = await access.withdrawIfTailnetOff(server, remove: { XCTFail("켜져 있을 때는 지우지 않는다"); return .failed })
        XCTAssertNil(untouched)

        var reconnects = 0
        access.reconnect = { reconnects += 1 }
        try access.setTailnetEnabled(false)
        XCTAssertEqual(reconnects, 1)
        XCTAssertEqual(kicked.withLock { $0 }, ["tailnet"])
        XCTAssertEqual(gate.sessions.map(\.id), ["lan"])
        XCTAssertFalse(gate.isCurrent(try XCTUnwrap(admissions[.tailnet])))
        XCTAssertTrue(gate.isCurrent(try XCTUnwrap(admissions[.lan])))
        guard case .unavailable = gate.check(lane: .tailnet, ip: "p", login: nil, cookie: BareumLane.tailnet.digest(gate.credentials)) else { return XCTFail() }
        XCTAssertTrue(monitor.current.tailnetNotice(error: nil, korean: true)?.contains("껐습니다") == true)
        let withdrawn = await access.withdrawIfTailnetOff(server, remove: remove)
        XCTAssertEqual(withdrawn, true)
        XCTAssertNil(host.access)
        let origin = await server.remoteOrigin
        XCTAssertNil(origin)
        XCTAssertTrue(try log().contains("serve --https=7453 off"))
        let failed = await access.withdrawIfTailnetOff(server, remove: { .failed })
        XCTAssertEqual(failed, false)
        XCTAssertNotNil(host.networkError)

        let restarted = BareumGateState()
        let nextHost = HostController()
        let again = BareumAccess(host: nextHost, gate: restarted, url: url, monitor: BareumStatusMonitor())
        try await again.bootstrap()
        guard case .unavailable = restarted.check(lane: .tailnet, ip: "p", login: nil, cookie: nil) else { return XCTFail() }
        try again.setTailnetEnabled(true)
        guard case .allowed = restarted.check(lane: .tailnet, ip: "p", login: nil, cookie: nil) else { return XCTFail() }
    }
}
