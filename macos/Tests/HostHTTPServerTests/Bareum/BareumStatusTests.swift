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

    @MainActor
    func testPeerSubtitleWithAndWithoutLastSeenOrLatency() {
        let lang = AppLanguage.shared
        let offline = DesktopPeer(id: "peer", name: "Fixture", available: false)
        let row = PeerRow(peer: offline, incoming: false, isConnecting: false,
                          onConnect: { _ in }, onWake: { _ in }, onCopyURL: { _ in }, onOpenTroubleshooting: nil)
        let seen = Date(timeIntervalSinceNow: -150)
        let cases: [(DesktopPeer, String)] = [
            (DesktopPeer(id: "peer", name: "Fixture", available: false, lastSeen: seen),
             lang.t("devices.offline") + " · " + lang.relativeTime(from: seen)),
            (offline, lang.t("devices.offline")),
            (DesktopPeer(id: "peer", name: "Fixture", available: true, latencyMs: 23, viewing: true),
             lang.t("devices.connected") + " · 23 ms"),
            (DesktopPeer(id: "peer", name: "Fixture", available: true, viewing: true),
             lang.t("devices.connected"))
        ]
        for (peer, subtitle) in cases {
            row.update(peer: peer, incoming: false, isConnecting: false, lang: lang)
            let expected = [peer.name, subtitle] + (peer.viewing ? [lang.t("devices.show")] : [])
            XCTAssertEqual(visibleLabels(in: row.view).sorted(), expected.sorted())
        }
    }

    @MainActor
    func testWakeResultReplacesOfflineSubtitleUntilPeerIsOnline() async throws {
        let lang = AppLanguage.shared
        let lan = LANInterface(mac: "02:00:00:00:00:01", ip: "192.0.2.1", broadcast: "192.0.2.255", subnet: "192.0.2.0/24")
        let peer = DesktopPeer(id: "peer", name: "Fixture", available: false, lan: [lan])
        let row = PeerRow(peer: peer, incoming: false, isConnecting: false,
                          onConnect: { _ in }, onWake: { _ in }, onCopyURL: { _ in }, onOpenTroubleshooting: nil)
        for (failure, key) in [(nil, "devices.waking"), ("Not on subnet", "devices.wakeNoRelay"),
                               ("Send failed", "devices.wakeFailed")] {
            let model = HubViewModel(host: HostController(), onSyncTailnet: { _ in XCTFail() },
                                     onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
            let finished = expectation(description: key)
            model.onChange = { state in
                if state.peerWakeFeedback[peer.id] != nil { finished.fulfill() }
            }
            model.wake(peer: peer) { interfaces, _, _ in
                XCTAssertEqual(interfaces, [lan])
                if let failure { throw NSError(domain: "Fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: failure]) }
                return WakeResult(mac: lan.mac, via: "Relay", relayed: true)
            }
            XCTAssertEqual(model.wakingPeerIDs, [peer.id])
            await fulfillment(of: [finished], timeout: 1)
            XCTAssertTrue(model.wakingPeerIDs.isEmpty)
            let feedback = try XCTUnwrap(model.peerWakeFeedback[peer.id])
            XCTAssertEqual(feedback, .init(message: lang.t(key), isError: failure != nil, detail: failure))
            row.update(peer: peer, incoming: false, isConnecting: false, wakeFeedback: feedback, lang: lang)
            XCTAssertTrue(visibleLabels(in: row.view).contains(lang.t(key)))
            XCTAssertFalse(visibleLabels(in: row.view).contains(lang.t("devices.offline")))
            let online = DesktopPeer(id: peer.id, name: peer.name, available: true)
            row.update(peer: online, incoming: false, isConnecting: false, wakeFeedback: feedback, lang: lang)
            XCTAssertTrue(visibleLabels(in: row.view).contains(lang.t("devices.online")))
            XCTAssertFalse(visibleLabels(in: row.view).contains(lang.t(key)))
        }
    }

    @MainActor
    func testQuitItemsUseTheirOwnMenuTitles() throws {
        let delegate = AppDelegate()
        let tray = NSMenu()
        delegate.menuNeedsUpdate(tray)
        let main = try XCTUnwrap(AppDelegate.makeMainMenu().items.first?.submenu)
        for (menu, key) in [(main, "menu.quit"), (tray, "menu.trayQuit")] {
            let quit = try XCTUnwrap(menu.items.first { $0.action == #selector(NSApplication.terminate(_:)) })
            XCTAssertEqual(quit.title, AppLanguage.t(key))
            XCTAssertEqual(quit.keyEquivalent, "q")
        }
    }

    func testStatusSourceInventory() throws {
        let source = sourceRoot()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil))
        let auditedWriters = try NSRegularExpression(pattern:
            #"\bblockedText\(\.[A-Za-z]+|"#
            + #""(?:status|menu|share|direct|devices)\.[A-Za-z.]+"|\b(?:loginDisabledText|updatesDisabledText|alertText)\("#
            + #"|(?:Status:   (?:Not running|Ready|Action required)|Tailscale HTTPS URL is not ready yet)"#)
        // 새 표시 경로와 사라진 키만 대조한다. 기기와 메뉴 문구는 위에서 실제 표시를 확인한다.
        var found = Set<String>()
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
                found.insert(String(contents[range]).trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
            }
        }
        var expected: Set<String> = [
            "Status:   Not running", "Status:   Ready", "Status:   Action required",
            "Tailscale HTTPS URL is not ready yet", "loginDisabledText(", "updatesDisabledText(", "alertText(",
            "devices.connect", "devices.connected", "devices.controlling", "devices.emptyTitle",
            "devices.errorTitle", "devices.looking", "devices.offline", "devices.online", "devices.show",
            "devices.wake", "devices.wakeFailed", "devices.wakeNoRelay", "devices.waking",
            "direct.active", "direct.inactive", "direct.noInterface", "direct.portApply", "direct.portHint",
            "direct.portInvalid", "direct.portTitle", "direct.portTooltip", "direct.rotateHelp", "direct.title",
            "menu.checkUpdates", "menu.connectTailscale", "menu.controlling", "menu.looking", "menu.noPeers",
            "menu.open", "menu.quit", "menu.trayQuit", "menu.unavailable", "menu.updateAvailable",
            "share.connecting", "share.copied", "share.copyLink", "share.scanOrCopy", "share.title",
            "status.connected", "status.offline", "status.ready", "status.setupNeeded"
        ]
        for surface in [BareumStatus.Surface.lanCard, .tailscaleCard, .devices, .menuTitle, .alert] {
            expected.insert("blockedText(." + surface.rawValue)
        }
        XCTAssertEqual(found.subtracting(expected).sorted(), [], "새 표시")
        XCTAssertEqual(expected.subtracting(found).sorted(), [], "사라진 표시")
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
