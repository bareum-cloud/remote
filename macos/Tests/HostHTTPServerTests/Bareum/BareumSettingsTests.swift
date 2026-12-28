import AppKit
import XCTest
@testable import TailRemote

@MainActor
final class BareumSettingsTests: XCTestCase {
    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("settings.json") }
    private let home = URL(string: "https://host.home.example:7453")!
    private let office = URL(string: "https://host.office.example:7453")!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: dir) }

    @MainActor
    private final class Launch {
        let host = HostController()
        let gate = BareumGateState()
        let monitor = BareumStatusMonitor()
        let access: BareumAccess
        var lanOpened = false

        init(_ url: URL) {
            host.directConfig = SettingsStore.loadDirectNetwork(from: url, tailscaleInstalled: { false })
            access = BareumAccess(host: host, gate: gate, url: url, monitor: monitor)
            host.onDirectConfigChanged = { [weak self] config, done in
                if config.enabled { self?.lanOpened = true }
                done(nil)
            }
        }

        // 테일넷에서 쿠키나 코드 없이 들어올 수 있는가.
        var openWithoutCode: Bool {
            if case .allowed(let admission) = gate.check(lane: .tailnet, ip: "p", login: nil, cookie: nil) { return admission.authenticated }
            return false
        }

        func cookie(_ lane: BareumLane = .tailnet) -> String { lane.digest(gate.credentials) }

        func accepts(_ cookie: String, _ lane: BareumLane = .tailnet) -> Bool {
            if case .allowed(let admission) = gate.check(lane: lane, ip: "p", login: nil, cookie: cookie) { return admission.authenticated }
            return false
        }
    }

    private func copies() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".unreadable-") }
    }

    // MARK: 6 — 읽지 못한 설정

    func testUnreadableSettingsStayClosedKeepACopyAndTellTheOwner() async throws {
        try SettingsStore.saveDirectNetwork(.init(enabled: false, token: "A3K9M7"), to: url)
        let good = try Data(contentsOf: url)
        let damaged = [Data(good.dropLast(5)), Data(), Data("[]".utf8), Data(#"{"directNetwork":7}"#.utf8),
                       Data(#"{"directNetwork":{"enabled":"no"}}"#.utf8), Data(#"{"bareumCookieKey":"AA==","bareumGeneration":3}"#.utf8)]
        for data in damaged {
            for name in try copies() { try FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
            try data.write(to: url)
            let launch = Launch(url)
            try await launch.access.bootstrap()
            XCTAssertFalse(launch.host.directConfig.enabled)
            XCTAssertFalse(launch.lanOpened)
            XCTAssertFalse(launch.gate.ready)
            XCTAssertTrue(launch.access.needsReview && launch.monitor.current.needsReview && launch.monitor.current.remoteBlocked)
            for korean in [true, false] {
                let text = try XCTUnwrap(launch.monitor.current.blockedText(.devices, korean: korean))
                XCTAssertTrue(text.contains(korean ? "설정 파일을 읽지 못함" : "Settings file unreadable"))
            }
            XCTAssertEqual(try Data(contentsOf: url), data, "주인이 고르기 전에는 파일을 바꾸지 않는다")

            // 코드나 LAN 을 바꾸는 다른 길도 열지 못한다.
            let refused = await withCheckedContinuation { cont in
                launch.host.updateDirect(enabled: true, rotateToken: true) { if case .failure = $0 { cont.resume(returning: true) } else { cont.resume(returning: false) } }
            }
            XCTAssertTrue(refused)
            XCTAssertFalse(launch.gate.ready || launch.lanOpened)

            // 다른 설정이 먼저 저장돼도 사본이 남고, 다시 켜도 닫혀 있다.
            SettingsStore.saveSkippedUpdateVersion("9.9.9", to: url)
            let saved = try copies()
            XCTAssertEqual(saved.count, 1)
            XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(saved[0])), data)
            let mode = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(saved[0]).path)[.posixPermissions] as? NSNumber
            XCTAssertEqual(mode?.intValue, 0o600)
            let again = Launch(url)
            try await again.access.bootstrap()
            XCTAssertTrue(again.access.needsReview)
            XCTAssertFalse(again.gate.ready || again.lanOpened || again.host.directConfig.enabled)
        }
    }

    func testOwnerCanStartWithNewSettings() async throws {
        try Data("{broken".utf8).write(to: url)
        let launch = Launch(url)
        try await launch.access.bootstrap()
        var reconnected = 0
        launch.access.reconnect = { reconnected += 1 }
        try await launch.access.startWithNewSettings()
        XCTAssertTrue(launch.gate.ready && launch.gate.required)
        XCTAssertFalse(launch.monitor.current.needsReview || launch.monitor.current.remoteBlocked || launch.lanOpened)
        XCTAssertEqual(reconnected, 1)
        XCTAssertEqual(try copies().count, 1)
        let next = Launch(url)
        try await next.access.bootstrap()
        XCTAssertFalse(next.access.needsReview)
        XCTAssertTrue(next.gate.ready)
        XCTAssertTrue(next.accepts(launch.cookie()))
    }

    func testMissingFileIsAFirstRun() async throws {
        let launch = Launch(url)
        XCTAssertTrue(launch.host.directConfig.enabled)
        try await launch.access.bootstrap()
        XCTAssertFalse(launch.access.needsReview)
        XCTAssertTrue(launch.gate.ready && launch.gate.required)
        // 앱을 켜기 전에 명령이 기기 목록만 저장한 파일도 첫 실행이다.
        try Data(#"{"wolPeers":{}}"#.utf8).write(to: url)
        XCTAssertFalse(Launch(url).access.needsReview)
        XCTAssertEqual(try copies(), [])
    }

    func testUnreadableFileIsNotReplacedWhenNoCopyCanBeKept() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try SettingsStore.saveDirectNetwork(.init(enabled: true, token: "A3K9M7"), to: url))
        var directory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue)
    }

    func testWindowOffersNewSettingsOnlyWhenNeeded() async throws {
        try Data("{broken".utf8).write(to: url)
        let launch = Launch(url)
        try await launch.access.bootstrap()
        let model = HubViewModel(host: launch.host, onSyncTailnet: { $0() }, onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
        launch.monitor.setServer(.listening)
        let controller = HubViewController(model: model, bareumStatusOverride: launch.monitor.current)
        _ = controller.view
        let chrome = controller.chrome
        XCTAssertFalse(chrome.notice.view.isHidden || chrome.notice.button.isHidden)
        XCTAssertTrue(chrome.access.view.isHidden)
        var asked = false
        chrome.actions.present = { _, reply in asked = true; reply(false) }
        chrome.notice.button.onClick?()
        XCTAssertTrue(asked && launch.access.needsReview)
        XCTAssertEqual(try copies().count, 0)
        try await launch.access.startWithNewSettings()
        model.refreshLocal()
        chrome.render(model.makeState(), status: launch.monitor.current)
        XCTAssertTrue(chrome.notice.button.isHidden)
        XCTAssertFalse(chrome.access.view.isHidden)
    }

    // MARK: 4 · 9 — 저장되는 세대와 테일넷

    func testGenerationIsStoredAndSurvivesRestart() async throws {
        let first = Launch(url)
        try await first.access.bootstrap()
        let cookie = first.cookie()
        let second = Launch(url)
        try await second.access.bootstrap()
        XCTAssertTrue(second.accepts(cookie), "다시 켜는 것만으로 로그아웃되지 않는다")
        second.access.tailnetConnected(home)
        try second.access.setRequired(false)
        try second.access.setRequired(true)
        XCTAssertFalse(second.accepts(cookie))
        let third = Launch(url)
        try await third.access.bootstrap()
        XCTAssertFalse(third.accepts(cookie), "올린 번호가 파일에 남아야 한다")
        XCTAssertTrue(third.accepts(second.cookie()))
    }

    // 앱이 꺼진 동안 명령으로 코드를 바꿨다가 우연히 같은 코드로 돌아와도 옛 쿠키는 끝난다.
    func testOfflineCodeChangeRaisesTheStoredGeneration() async throws {
        let first = Launch(url)
        try await first.access.bootstrap()
        let cookie = first.cookie()
        let original = first.host.directConfig
        var changed = original
        changed.token = BareumAccess.newCode(replacing: original.token)
        try SettingsStore.saveDirectNetwork(changed, to: url)
        try SettingsStore.saveDirectNetwork(original, to: url)
        let next = Launch(url)
        try await next.access.bootstrap()
        XCTAssertFalse(next.accepts(cookie))
        changed = next.host.directConfig
        changed.enabled.toggle()
        try SettingsStore.saveDirectNetwork(changed, to: url)
        let last = Launch(url)
        try await last.access.bootstrap()
        XCTAssertTrue(last.accepts(next.cookie()), "LAN 값만 바뀌면 번호는 그대로다")
    }

    func testTurningTailnetBackOnRequiresCodeAcrossRestartAndOfflineCLI() async throws {
        let first = Launch(url)
        try await first.access.bootstrap()
        first.access.tailnetConnected(home)
        try first.access.setRequired(false)
        let before = first.gate.credentials.generation
        try first.access.setTailnetEnabled(false)
        XCTAssertNil(first.gate.credentials.openTailnet)
        XCTAssertEqual(first.gate.credentials.generation, before + 1)
        XCTAssertThrowsError(try first.access.setRequired(false))

        var cli = TailRemoteCLI()
        cli.isRunning = { false }
        cli.request = { _, _, _, _ in .notRunning }
        cli.loadDirect = { [url] in SettingsStore.loadDirectNetwork(from: url, tailscaleInstalled: { false }) }
        cli.saveDirect = { [url] in try SettingsStore.saveDirectNetwork($0, to: url) }
        cli.emit = { _, _ in }
        for action in ["off", "on"] {
            XCTAssertEqual(cli.execute(["direct", action]), 0)
            let saved = Launch(url)
            XCTAssertEqual(saved.host.directConfig.enabled, action == "on")
            try await saved.access.bootstrap()
            XCTAssertFalse(saved.gate.credentials.tailnetEnabled)
            XCTAssertNil(saved.gate.credentials.openTailnet)
        }
        for legacy in [false, true] {
            try SettingsStore.update(at: url) { root in
                root["bareumTailnetOff"] = true
                if legacy { root["bareumOpenTailnet"] = "home.example" }
            }
            let next = Launch(url)
            try await next.access.bootstrap()
            try next.access.setTailnetEnabled(true)
            next.access.tailnetConnected(home)
            XCTAssertTrue(next.gate.required)
            XCTAssertFalse(next.openWithoutCode)
            XCTAssertNil(BareumSettings.credentials(in: BareumSettings.read(url)).openTailnet)
        }
    }

    func testOpenAccessIsTiedToOneTailnetAndPersists() async throws {
        let first = Launch(url)
        try await first.access.bootstrap()
        first.access.tailnetConnected(home)
        let cookie = first.cookie()
        try first.access.setRequired(false)
        XCTAssertTrue(first.openWithoutCode)

        let second = Launch(url)
        try await second.access.bootstrap()
        XCTAssertFalse(second.openWithoutCode, "어느 테일넷인지 확인하기 전에는 열지 않는다")
        second.access.tailnetConnected(home)
        XCTAssertTrue(second.openWithoutCode, "재시작 뒤에도 고른 값이 남는다")
        XCTAssertFalse(second.monitor.current.requireCode)

        second.access.tailnetConnected(office)
        XCTAssertFalse(second.openWithoutCode)
        XCTAssertTrue(second.monitor.current.requireCode)
        XCTAssertFalse(second.accepts(cookie))
        second.access.tailnetConnected(home)
        XCTAssertFalse(second.openWithoutCode, "돌아와도 저절로 열리지 않는다")

        let third = Launch(url)
        try await third.access.bootstrap()
        third.access.tailnetConnected(home)
        XCTAssertFalse(third.openWithoutCode)
    }

    func testAnotherTailnetAfterRestartAlsoRequiresTheCode() async throws {
        let first = Launch(url)
        try await first.access.bootstrap()
        first.access.tailnetConnected(home)
        try first.access.setRequired(false)
        let second = Launch(url)
        try await second.access.bootstrap()
        second.access.tailnetConnected(office)
        XCTAssertFalse(second.openWithoutCode)
        let third = Launch(url)
        try await third.access.bootstrap()
        third.access.tailnetConnected(home)
        XCTAssertFalse(third.openWithoutCode)
    }

    func testRequirementTurnsOnInMemoryEvenIfSavingFails() async throws {
        let launch = Launch(url)
        try await launch.access.bootstrap()
        launch.access.tailnetConnected(home)
        try launch.access.setRequired(false)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        launch.access.tailnetConnected(office)
        XCTAssertFalse(launch.openWithoutCode)
    }
}
