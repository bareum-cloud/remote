import XCTest
@testable import TailRemote

final class BareumAccessTests: XCTestCase {
    @MainActor
    func testRotationSurvivesListenerFailureAndPortChange() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let host = HostController()
        host.directConfig = DirectNetworkConfig(enabled: true)
        let gate = BareumGateState()
        let access = BareumAccess(host: host, gate: gate, url: url, monitor: BareumStatusMonitor())
        XCTAssertFalse(gate.ready)
        try await access.bootstrap()
        XCTAssertTrue(gate.ready && gate.required)
        let old = host.directConfig.token
        XCTAssertEqual(old.count, 6)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        host.onDirectConfigChanged = { config, done in
            XCTAssertTrue(DirectNetworkConfig.constantTimeEqual(config.token, SettingsStore.loadDirectNetwork(from: url).token))
            XCTAssertTrue(DirectNetworkConfig.constantTimeEqual(config.token, host.directConfig.token))
            guard case .allowed = gate.check(lane: .tailnet, ip: "peer", login: config.token, cookie: nil) else {
                XCTFail(); done(nil); return
            }
            done(PlatformError("fixture", status: 500))
        }
        let rotated = await withCheckedContinuation { cont in access.rotate { cont.resume(returning: $0) } }
        XCTAssertTrue(rotated)
        XCTAssertNotNil(host.directError)
        let current = host.directConfig.token
        XCTAssertFalse(DirectNetworkConfig.constantTimeEqual(old, current))
        host.onDirectConfigChanged = nil
        XCTAssertThrowsError(try access.setRequired(false), "연결된 테일넷을 모르면 열지 않는다")
        XCTAssertTrue(gate.required)
        access.tailnetConnected(try XCTUnwrap(URL(string: "https://host.home.example:7453")))
        try access.setRequired(false)
        XCTAssertFalse(gate.required)
        try access.setRequired(true)
        for enabled in [false,true] {
            _ = try await withCheckedThrowingContinuation { cont in
                host.updateDirect(enabled: enabled, port: 16543) { cont.resume(with: $0) }
            } as DirectNetworkConfig
        }
        let restart = HostController()
        restart.directConfig = SettingsStore.loadDirectNetwork(from: url)
        let restarted = BareumGateState()
        let second = BareumAccess(host: restart, gate: restarted, url: url, monitor: BareumStatusMonitor())
        try await second.bootstrap()
        XCTAssertTrue(DirectNetworkConfig.constantTimeEqual(restart.directConfig.token, current))
        for lane in [BareumLane.lan, .tailnet] {
            guard case .rejected = restarted.check(lane: lane, ip: "peer", login: old, cookie: nil),
                  case .allowed(let login) = gate.check(lane: lane, ip: "peer", login: current, cookie: nil),
                  case .allowed(let again) = restarted.check(lane: lane, ip: "peer", login: current, cookie: nil) else { return XCTFail() }
            XCTAssertTrue(login.header == again.header && login.header != nil)
        }
        let moved = dir.appendingPathComponent("saved")
        try FileManager.default.moveItem(at: url, to: moved)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let failed = await withCheckedContinuation { cont in second.rotate { cont.resume(returning: !$0) } }
        XCTAssertTrue(failed)
        XCTAssertTrue(DirectNetworkConfig.constantTimeEqual(current, restart.directConfig.token))
        guard case .allowed = restarted.check(lane: .tailnet, ip: "peer", login: current, cookie: nil) else { return XCTFail() }
    }

    @MainActor
    func testSwitchOnceAndCapability() {
        var input = BareumInput()
        var count = 0
        for root in [true,false] {
            for down in [true,true,false] {
                XCTAssertTrue(input.handle("CapsLock", down: down, repeatKey: false, root: root) { count += 1; return true })
            }
            XCTAssertEqual(count, root ? 0 : 1)
            for supported in [true,false] {
                let features = BareumInput.payload(root: root, console: { true }, supported: { supported })["features"] as? [String]
                XCTAssertEqual(features, supported && !root ? [BareumInput.feature] : [])
            }
        }
        XCTAssertFalse(input.handle("CapsLock", down: true, repeatKey: false, root: false) { false })
        XCTAssertFalse(input.handle("CapsLock", down: true, repeatKey: true, root: false) { XCTFail(); return true })
        let hidden = BareumInput.payload(root: false, console: { false }, supported: { true })
        XCTAssertEqual(hidden["features"] as? [String], [])
        XCTAssertFalse(TSAccess.isInstalled(candidates: []))
    }

    func testOpenAndRequiredPresentation() throws {
        for required in [true,false] {
            let status = BareumStatus(server: .listening, remoteBlocked: false, requireCode: required)
            for ko in [true,false] {
                let line = BareumStatusLine(status, korean: ko)
                XCTAssertEqual(line.tone, required ? .green : .orange)
                XCTAssertEqual(line.fix, required ? nil : .require)
                XCTAssertEqual(status.blockedText(.menuTitle, korean: ko), required ? nil : (ko ? "코드 없음" : "No code"))
                for surface in [BareumStatus.Surface.banner, .windowBadge, .devices, .lanCard, .tailscaleCard] {
                    XCTAssertNil(status.blockedText(surface, korean: ko))
                }
            }
        }
    }
}
