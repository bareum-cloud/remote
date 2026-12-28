import AppKit
import XCTest
@testable import TailRemote

final class BareumStatusTests: XCTestCase {
    @MainActor
    func testPresentationMatrix() throws {
        let absent = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .absent)
        let live = BareumOriginalPresence(app: .present, daemon: .present, serve: .present)
        let unknown = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .unknown,
                                             serveFailure: .serveQueryFailed)
        for korean in [true, false] {
            for (presence, lan) in [(absent, false), (live, false), (unknown, false), (absent, true)] {
                let status = BareumStatus(server: .failed, original: presence, checkedAt: Date(timeIntervalSince1970: 0))
                for surface in [BareumStatus.Surface.devices, .lanCard, .tailscaleCard, .alert] {
                    let message = try XCTUnwrap(status.blockedText(surface, korean: korean, lanConfigured: lan))
                    XCTAssertTrue(message.contains(status.blockReason(korean: korean)))
                    XCTAssertFalse(message.contains("KST"))
                    XCTAssertEqual(message.contains("TailRemote:"), surface == .alert && presence != absent)
                    if surface == .alert && presence == unknown {
                        XCTAssertTrue(message.contains(korean ? "Serve 조회 실패" : "Serve query failed"))
                    }
                    if surface == .lanCard && lan {
                        XCTAssertTrue(message.contains(korean ? "LAN 설정: 켜짐" : "LAN setting: on"))
                    }
                }
                let lang = AppLanguage.shared
                let lanCard = DirectShareCard()
                let tailscaleCard = TailscaleShareCard()
                lanCard.update(state: hubState(lan: lan), lang: lang, status: status)
                tailscaleCard.update(state: hubState(lan: lan), lang: lang, status: status)
                let cardKorean = lang.resolvedCode == "ko"
                XCTAssertTrue(visibleLabels(in: lanCard.view).contains(
                    try XCTUnwrap(status.blockedText(.lanCard, korean: cardKorean, lanConfigured: lan))))
                XCTAssertTrue(visibleLabels(in: tailscaleCard.view).contains(
                    try XCTUnwrap(status.blockedText(.tailscaleCard, korean: cardKorean))))
                XCTAssertTrue(status.alertText("Fixture", korean: korean).contains(
                    try XCTUnwrap(status.blockedText(.alert, korean: korean))))
                XCTAssertNil(status.loginDisabledText(korean: korean))
                XCTAssertNotNil(status.updatesDisabledText(korean: korean))
                XCTAssertNil(status.blockedText(.banner, korean: korean))
                XCTAssertEqual(BareumStatusLine(status, korean: korean).original == nil, presence == absent)
            }
        }
    }

    func testReadyStateDoesNotRepeatAccessTimeOrServer() throws {
        let status = BareumStatus(server: .listening, remoteBlocked: false, checkedAt: Date())
        for korean in [true, false] {
            let line = BareumStatusLine(status, korean: korean)
            XCTAssertEqual(line.text, korean ? "준비됨 · 접속 코드 사용 중" : "Ready · Access code on")
            XCTAssertNil(status.blockedText(.banner, korean: korean))
            XCTAssertNil(status.blockedText(.menuTitle, korean: korean))
        }
    }

    @MainActor
    private func visibleLabels(in view: NSView) -> [String] {
        guard !view.isHidden else { return [] }
        return ((view as? NSTextField).map { [$0.stringValue] } ?? [])
            + view.subviews.flatMap { visibleLabels(in: $0) }
    }

    private func hubState(lan: Bool) -> HubState {
        HubState(languageCode: "en", deviceName: "Fixture", remoteURL: nil, networkError: nil, displayError: nil,
                 screenRecording: true, accessibility: true, launchAtLogin: false, lockScreenAccess: false,
                 connections: 0, peers: [], incomingPeerIDs: [], connectingPeerIDs: [], wakingPeerIDs: [],
                 peerWakeFeedback: [:], copiedPeerID: nil, discovering: true, discoveryError: nil, copied: false,
                 directEnabled: lan, directPort: BareumIdentity.lanPort, directToken: "", directInterfaces: [],
                 selectedDirectAddress: "", directError: nil, directCopied: false, shareTab: .direct,
                 aiCopiedTarget: nil, updaterState: .idle, appVersion: "1.2.2")
    }

    @MainActor
    func testStartingAndStoppedAfterListeningDiffer() throws {
        let monitor = BareumStatusMonitor()
        XCTAssertEqual(monitor.current.phase, .starting)
        monitor.setServer(.starting)
        XCTAssertEqual(monitor.current.phase, .starting)
        monitor.setServer(.listening)
        monitor.setServer(.stopped)
        XCTAssertEqual(monitor.current.phase, .blocked)
        monitor.setServer(.starting, error: "Fixture")
        XCTAssertEqual(monitor.current.phase, .blocked)
    }

    @MainActor
    func testStatusEndpointRejectsNonLocalRequestsIndependently() throws {
        let monitor = BareumStatusMonitor()
        monitor.setServer(.listening)
        for local in [false, true] {
            let request = HostRequest(method: "GET", path: BareumStatus.path, body: Data(), local: local,
                                      direct: false, directToken: nil, clientIP: nil, hostHeader: nil)
            let response = try XCTUnwrap(monitor.response(to: request))
            XCTAssertEqual(response.status, local ? 200 : 403)
            if local {
                XCTAssertEqual(try JSONDecoder().decode(BareumStatus.self, from: response.body).server, .listening)
            }
        }
    }

    @MainActor
    func testWindowRendersStatusChangesAndLoginNoticeWithoutShowingWindow() throws {
        _ = NSApplication.shared
        let monitor = BareumStatusMonitor.shared
        let previous = monitor.current
        defer { monitor.setServer(previous.server, error: previous.startupError) }
        monitor.setServer(.starting)
        let model = HubViewModel(host: HostController(), onSyncTailnet: { $0() }, onOpenPeer: { _ in },
                                 onPeersUpdated: { _ in }, readRecent: { [:] })
        let controller = HubViewController(model: model)
        _ = controller.view
        // 허브 값은 바꾸지 않고 상태 알림만 보낸다.
        let state = model.makeState()
        controller.render(state)
        let korean = AppLanguage.shared.resolvedCode == "ko"
        XCTAssertEqual(controller.launchAtLoginCheckbox.toolTip, monitor.current.loginDisabledText(korean: korean))
        XCTAssertNil(controller.launchAtLoginCheckbox.toolTip)
        monitor.setServer(.failed, error: "Fixture port unavailable")
        XCTAssertTrue(controller.statusPill.isHidden)
        XCTAssertEqual(controller.chrome.bar.title.stringValue, korean ? "원격 접속 막힘" : "Remote access blocked")
        XCTAssertTrue(visibleLabels(in: controller.view).contains(monitor.current.blockReason(korean: korean)))
    }

    func testAppStartsStatusPollingDuringLaunch() throws {
        let app = try String(contentsOf: sourceRoot().appendingPathComponent("App.swift"), encoding: .utf8)
        let launch = try XCTUnwrap(app.components(separatedBy: "func applicationDidFinishLaunching").last)
            .components(separatedBy: "private var logTailnetErrors")[0]
        XCTAssertTrue(launch.contains("if !uiTestMode { monitor.start {"))
        XCTAssertLessThan(try XCTUnwrap(launch.range(of: "monitor.start")).lowerBound,
                          try XCTUnwrap(launch.range(of: "if !loginLaunch { self.showMainWindow")).lowerBound)
    }

    private func sourceRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TailRemote")
    }

    func testSourceStatusWritersMatchPresentationMatrix() throws {
        let source = sourceRoot()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil))
        let auditedWriters = try NSRegularExpression(pattern:
            #"\bblockedText\(\.[A-Za-z]+|"#
            + #""(?:status|menu|share|direct|devices)\.[A-Za-z.]+"|\b(?:loginDisabledText|updatesDisabledText|alertText)\("#
            + #"|(?:Status:   (?:Not running|Ready|Action required)|Tailscale HTTPS URL is not ready yet)"#)
        var found: [String: Int] = [:]
        for case let url as URL in files where url.pathExtension == "swift" {
            guard !["AppLanguageStrings.swift", "UITestHarness.swift"].contains(url.lastPathComponent) else { continue }
            let contents = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(contents.contains("withMode("), url.lastPathComponent)
            if url.pathComponents.contains("UI") || url.lastPathComponent.hasPrefix("Bareum") && !url.lastPathComponent.hasPrefix("BareumCLI") {
                for removed in ["확인 시각", "서버:"] {
                    XCTAssertFalse(contents.contains(removed), url.lastPathComponent)
                }
            }
            for match in auditedWriters.matches(in: contents, range: NSRange(contents.startIndex..., in: contents)) {
                let range = try XCTUnwrap(Range(match.range, in: contents))
                guard !contents[..<range.lowerBound].hasSuffix("func ") else { continue }
                let key = String(contents[range])
                found[key, default: 0] += 1
            }
        }
        var expected: [String: Int] = [
            "Status:   Not running": 1, "Status:   Ready": 1, "Status:   Action required": 1,
            "Tailscale HTTPS URL is not ready yet": 1,
        ]
        for surface in [BareumStatus.Surface.lanCard, .tailscaleCard, .devices, .menuTitle, .alert] {
            expected["blockedText(." + surface.rawValue] = 1
        }
        let localizationUses = [
            "devices.connect": 3, "devices.connected": 1, "devices.waking": 1, "devices.controlling": 1,
            "devices.emptyTitle": 1, "devices.errorTitle": 1, "devices.looking": 1, "devices.offline": 2,
            "devices.online": 1, "devices.show": 2, "devices.wake": 3,
            "devices.wakeFailed": 1, "devices.wakeNoRelay": 1, "devices.wakeSentVia": 1,
            "direct.active": 1, "direct.inactive": 1, "direct.noInterface": 1, "direct.portApply": 1,
            "direct.portHint": 2, "direct.portInvalid": 1, "direct.portTitle": 3, "direct.portTooltip": 1,
            "direct.rotateHelp": 2, "direct.title": 1, "menu.checkUpdates": 4, "menu.connectTailscale": 1,
            "menu.controlling": 1, "menu.looking": 1, "menu.noPeers": 2,
            "menu.open": 1, "menu.quit": 1, "menu.trayQuit": 1, "menu.unavailable": 1, "menu.updateAvailable": 2,
            "share.connecting": 1, "share.copied": 4, "share.copyLink": 2, "share.scanOrCopy": 1, "share.title": 1,
            "status.connected": 1, "status.offline": 1, "status.ready": 1, "status.setupNeeded": 1
        ]
        for (key, count) in localizationUses { expected["\"\(key)\""] = count }
        expected["loginDisabledText("] = 2
        expected["updatesDisabledText("] = 1
        expected["alertText("] = 3
        XCTAssertEqual(found, expected)
    }

    @MainActor
    func testPollingUpdatesWithoutAWindow() async {
        let first = BareumOriginalPresence(app: .present, daemon: .absent, serve: .absent)
        let second = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .unknown)
        var readings = [first, second]
        let monitor = BareumStatusMonitor(idleInterval: .milliseconds(20), read: { BareumStatus(original: readings.isEmpty ? second : readings.removeFirst(), checkedAt: Date()) })
        let changed = expectation(description: "처음 확인한 뒤 창 없이 다시 확인한다")
        monitor.start { status in
            if status.original == second { changed.fulfill() }
        }
        await fulfillment(of: [changed], timeout: 1)
        monitor.stop()
        XCTAssertEqual(monitor.current.original, second)
        XCTAssertNotNil(monitor.current.checkedAt)
    }

    @MainActor
    func testWindowVisibilityReschedulesPolling() async {
        let initial = expectation(description: "첫 조회")
        let visible = expectation(description: "창이 보일 때 두 번 조회")
        let hidden = expectation(description: "창을 닫은 뒤에는 짧은 간격으로 조회하지 않음")
        hidden.isInverted = true
        var reads = 0
        var closed = false
        let monitor = BareumStatusMonitor(idleInterval: .seconds(30), visibleInterval: .milliseconds(25)) {
            reads += 1
            if reads == 1 { initial.fulfill() }
            if reads == 3 { visible.fulfill() }
            if closed { hidden.fulfill() }
            return BareumStatus(checkedAt: Date())
        }
        monitor.start { _ in }
        defer { monitor.stop() }
        await fulfillment(of: [initial], timeout: 1)
        monitor.setWindowVisible(true)
        await fulfillment(of: [visible], timeout: 1)
        monitor.setWindowVisible(false)
        closed = true
        await fulfillment(of: [hidden], timeout: 0.15)
        XCTAssertEqual(reads, 3)
    }

    func testOnlyLoopbackCanReachLocalManagementEvenWithoutForwardingHeaders() {
        for address in ["192.0.2.10", "2001:db8::10"] {
            XCTAssertFalse(HostHTTPServer.isBareumLocalClient(ip: address, headers: [:], verifiedProxy: { false }))
        }
        for address in ["127.0.0.1", "::1", "::ffff:127.0.0.1"] {
            XCTAssertTrue(HostHTTPServer.isBareumLocalClient(ip: address, headers: [:], verifiedProxy: { false }))
        }
    }

    func testPublicationGateWithoutBonjour() {
        let advertiser = DirectNetworkAdvertiser()
        for (url, port) in [(nil, UInt16(17444)), ("https://host.example:7453", nil)] {
            advertiser.sync(remoteURL: url, directPort: port, publish: { _, _ in
                XCTFail("차단된 빌드가 광고를 요청했습니다.")
            })
        }
        XCTAssertFalse(advertiser.isAdvertising)
    }

    // 앱을 켜지 않고는 App 의 부르는 순서를 실행할 수 없어 그 줄만 글자로 본다. 나머지는 실제 객체로 시험한다.
    func testAppCallsTheTestedStartupAndPublicationSteps() throws {
        let app = try String(contentsOf: sourceRoot().appendingPathComponent("App.swift"), encoding: .utf8)
        let steps = ["PrivilegedInputDaemon.run()", "BareumQuit.waitForPrevious(CommandLine.arguments)", "TailRemoteCLI.shouldHandle",
                     "BareumAccess(host: host, gate: server.bareum)", "access.removeRoute = { BareumServeRoute.remove(until: $0) }",
                     "try await server.bareumRun()",
                     "bareumAccess?.start(self.server) == true", "await self.connectTailnet()",
                     "func applicationWillTerminate", "tailnetRecovery.stop()", "host.bareumAccess?.quit()",
                     "bareum.maySync else { return false }", "bareum.withdrawIfTailnetOff(server)",
                     "bareum.mayPublish else { return false }", "TSAccess.connectWithGrace", "bareum.tailnetConnected(access.url)", "server.setRemoteURL(access.url)"]
        let positions = try steps.map { try XCTUnwrap(app.range(of: $0), $0).lowerBound }
        XCTAssertEqual(positions, positions.sorted())
        XCTAssertFalse(app.contains(".register()"))
    }

    @MainActor
    func testBothRemotePoliciesInCardsAndWarning() throws {
        let lang = AppLanguage.shared
        let korean = lang.resolvedCode == "ko"
        for required in [true,false] {
            let status = BareumStatus(server: .listening, remoteBlocked: false, requireCode: required)
            let lan = DirectShareCard()
            let tail = TailscaleShareCard()
            lan.update(state: hubState(lan: true), lang: lang, status: status)
            tail.update(state: hubState(lan: true), lang: lang, status: status)
            for (surface, view) in [(BareumStatus.Surface.lanCard,lan.view),(.tailscaleCard,tail.view)] {
                XCTAssertNil(status.blockedText(surface, korean: korean))
                XCTAssertFalse(visibleLabels(in: view).contains { $0.contains(korean ? "코드 필요" : "Code required") })
            }
            let line = BareumStatusLine(status, korean: korean)
            XCTAssertEqual(line.fix == .require, !required)
        }
    }
}
