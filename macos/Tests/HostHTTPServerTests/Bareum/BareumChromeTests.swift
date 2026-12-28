import AppKit
import XCTest
@testable import TailRemote

#if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
@MainActor
final class BareumChromeTests: XCTestCase {
    private let absent = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .absent)

    func testIndependentStatusSessionsAndNoticeOnEveryTab() throws {
        _ = NSApplication.shared
        let model = UITestHarness.model(HostController())
        model.remoteURL = "https://desk.example:7453"
        model.networkError = nil
        model.directEnabled = false
        model.directError = nil
        let saved = model.shareTab
        defer { model.shareTab = saved }
        let flags = [false, true]
        var checked = 0
        for blocked in flags {
            for open in flags {
                for original in flags {
                    let status = BareumStatus(server: .listening, remoteBlocked: blocked,
                                              original: .init(app: original ? .present : .absent, daemon: .absent, serve: .absent),
                                              requireCode: !open, needsReview: blocked)
                    let vc = HubViewController(model: model, bareumStatusOverride: status)
                    _ = vc.view
                    let chrome = vc.chrome
                    for missing in flags {
                        model.screenRecording = !missing
                        model.accessibility = !missing
                        for n in 0...2 {
                            chrome.sampleConnections = UITestHarness.connections(n)
                            for tab in BareumChrome.Tab.allCases {
                                chrome.select(tab)
                                let state = model.makeState()
                                let line = BareumStatusLine(status, state: state, connections: UITestHarness.connections(n), installed: true)
                                let expected: BareumStatusLine.Tone = blocked ? .red : open ? .orange : missing ? .amber : n > 0 ? .blue : .green
                                XCTAssertEqual(line.tone, expected)
                                XCTAssertEqual(line.fix, open && !blocked ? .require : nil)
                                XCTAssertEqual(chrome.bar.title.stringValue, line.title)
                                XCTAssertEqual(chrome.bar.sessions.isHidden, n == 0)
                                let ko = state.languageCode == "ko"
                                let button: String
                                if n == 0 {
                                    button = ""
                                } else if blocked || open || missing {
                                    button = ko ? "\(n)대 접속 중" : "\(n) connected"
                                } else {
                                    button = n == 1 ? (ko ? "끊기" : "Disconnect") : (ko ? "모두 보기" : "Show All")
                                }
                                XCTAssertEqual(chrome.bar.sessions.title, button)
                                XCTAssertEqual(chrome.bar.fix.isHidden, !open || blocked)
                                XCTAssertEqual(chrome.original.view.isHiddenOrHasHiddenAncestor, !original)
                                XCTAssertEqual(chrome.notice.view.isHidden, !blocked)
                                XCTAssertEqual(chrome.devicesSelected, tab == .devices)
                                XCTAssertEqual(chrome.access.view.isHidden, blocked || tab == .devices)
                                XCTAssertEqual(vc.shareCard.isHidden, blocked || missing)
                                XCTAssertEqual(vc.permissionsBanner.view.isHidden, blocked || !missing)
                                XCTAssertFalse(vc.titlebarTabsContainer.isHidden)
                                XCTAssertTrue(vc.statusPill.isHidden)
                                XCTAssertEqual(vc.tailscaleTabBtn.control.customAccessibilityValue as? Int, tab == .tailscale ? 1 : 0)
                                if blocked {
                                    XCTAssertTrue(chrome.actions.accessMenu(settingsOnly: false).items.allSatisfy { !$0.isEnabled })
                                }
                                checked += 1
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 144)
    }

    func testStatusTableAndMenuHeader() throws {
        let live = BareumStatus(server: .listening, remoteBlocked: false, original: absent)
        var off = live
        off.tailnetEnabled = false
        var open = live
        open.requireCode = false
        var failed = live
        failed.startupError = "fixture"
        for ko in [true, false] {
            func check(_ line: BareumStatusLine, _ tone: BareumStatusLine.Tone, _ korean: String, _ english: String,
                       _ fix: BareumStatusLine.Fix? = nil) {
                XCTAssertEqual(line.text, ko ? korean : english)
                XCTAssertEqual(line.tone, tone)
                XCTAssertEqual(line.fix, fix)
            }
            check(.init(live, korean: ko), .green, "준비됨 · 접속 코드 사용 중", "Ready · Access code on")
            check(.init(off, korean: ko, lan: true), .green, "준비됨 · LAN / VPN으로만 받는 중", "Ready · LAN / VPN only")
            check(.init(off, korean: ko), .gray, "원격 접속 꺼짐 · Tailscale과 LAN / VPN을 모두 꺼 두었습니다",
                  "Remote access off · Tailscale and LAN / VPN are both off")
            check(.init(off, korean: ko, lan: true, lanFailed: true), .amber, "LAN / VPN을 열지 못함", "Could not start LAN / VPN")
            check(.init(live, korean: ko, permissions: 2), .amber, "설정 필요 · macOS 권한 2개", "Setup needed · 2 macOS permissions")
            check(.init(.init(), korean: ko), .gray, "시작하는 중…", "Starting…")
            check(.init(failed, korean: ko), .red, "원격 접속 막힘 · 서버를 시작하지 못했습니다. 앱을 다시 켜세요",
                  "Remote access blocked · The server could not start. Restart the app")
            check(.init(live, korean: ko, error: "login.tailscale.com/admin/dns"), .amber,
                  "오프라인 · Tailscale HTTPS 인증서가 필요합니다", "Offline · Tailscale HTTPS certificate required")
            check(.init(open, korean: ko), .orange, "코드 없이 열려 있음 · 같은 Tailscale 네트워크의 기기 누구나 조작 가능",
                  "Open without a code · Any device on your Tailscale network can control this Mac", .require)
            for installed in [true, false] {
                check(.init(live, korean: ko, online: false, installed: installed), .amber,
                      "오프라인 · Tailscale에 연결되지 않음", "Offline · Not connected to Tailscale", installed ? .connect : nil)
            }
            let one = BareumStatusLine(live, korean: ko, connections: UITestHarness.connections(1))
            check(one, .blue, "서재 MacBook Pro 접속 중 · 14:02 KST부터", "서재 MacBook Pro connected · since 14:02 KST")

            for n in 0...2 {
                let sessions = UITestHarness.connections(n)
                let ready = BareumStatusLine(live, korean: ko, connections: sessions)
                let readyTitles = ko ? [nil, "끊기", "모두 보기"] : [nil, "Disconnect", "Show All"]
                XCTAssertEqual(ready.sessionButtonTitle, readyTitles[n])
                let otherStates = [
                    BareumStatusLine(failed, korean: ko, connections: sessions),
                    BareumStatusLine(open, korean: ko, connections: sessions),
                    BareumStatusLine(.init(), korean: ko, connections: sessions),
                    BareumStatusLine(live, korean: ko, connections: sessions, permissions: 1),
                    BareumStatusLine(live, korean: ko, connections: sessions, lan: true, lanFailed: true),
                    BareumStatusLine(off, korean: ko, connections: sessions),
                    BareumStatusLine(live, korean: ko, connections: sessions, online: false)
                ]
                for line in otherStates {
                    XCTAssertEqual(line.sessionButtonTitle, n == 0 ? nil : (ko ? "\(n)대 접속 중" : "\(n) connected"))
                }
            }
        }
        let menu = NSMenu()
        let menus = BareumMenus(host: HostController(), show: {}, update: {}, connect: {})
        failed.original.app = .present
        menus.header(menu, status: failed)
        let line = BareumStatusLine(failed, korean: AppLanguage.shared.resolvedCode == "ko")
        XCTAssertEqual(menu.items.first?.title, line.text)
        XCTAssertEqual(menu.items[1].title, line.original)
    }

    func testDisconnectUsesDisplayedSessionAndRefreshesAfterReplacement() throws {
        _ = NSApplication.shared
        let host = HostController()
        let gate = BareumGateState()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("settings.json")
        let access = BareumAccess(host: host, gate: gate, url: url, monitor: BareumStatusMonitor())
        gate.install(.init())
        gate.replace(.fresh().replacing(code: BareumAccess.newCode(replacing: "")))
        let model = UITestHarness.model(host)
        let live = BareumStatus(server: .listening, remoteBlocked: false, original: absent)
        let bar = BareumStatusBar(actions: BareumActions(model: model, status: { live }, window: { nil }))
        func add(_ id: String, ip: String) {
            guard case .allowed(let admission) = gate.check(lane: .lan, ip: ip, login: nil,
                                                           cookie: BareumLane.lan.digest(gate.credentials)) else {
                return XCTFail("시험 세션이 거절되었습니다")
            }
            XCTAssertTrue(gate.complete(admission, session: .init(id: id, lane: .lan, ip: ip)))
        }
        var displayed: HubState?
        model.onChange = { state in
            displayed = state
            bar.render(.init(live, korean: false, connections: state.bareumConnections))
        }
        add("a", ip: "192.0.2.1")
        model.refreshLocal()
        let initial = try XCTUnwrap(displayed)
        XCTAssertEqual(bar.title.stringValue, "192.0.2.1 connected")
        XCTAssertEqual(bar.sessions.title, "Disconnect")

        access.disconnect("a")
        add("b", ip: "192.0.2.2")
        bar.sessions.performClick(nil)
        XCTAssertEqual(gate.active().map(\.id), ["b"])
        displayed = nil
        model.refreshLocal()
        let updated = try XCTUnwrap(displayed)
        XCTAssertEqual(updated.connections, initial.connections)
        XCTAssertEqual(updated.bareumConnections.map(\.id), ["b"])
        XCTAssertEqual(bar.title.stringValue, "192.0.2.2 connected")

        add("c", ip: "192.0.2.3")
        bar.sessions.performClick(nil)
        XCTAssertEqual(gate.active().map(\.id), ["c"])
    }

    func testConfirmationsCancelAndCommitFromEachControl() async throws {
        _ = NSApplication.shared
        let host = HostController()
        host.directConfig = DirectNetworkConfig(enabled: false)
        let gate = BareumGateState()
        let monitor = BareumStatusMonitor()
        monitor.setServer(.listening)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("settings.json")
        let access = BareumAccess(host: host, gate: gate, url: url, monitor: monitor)
        try await access.bootstrap()
        gate.install(.init())
        let model = UITestHarness.model(host)
        let actions = BareumActions(model: model, status: { monitor.current }, window: { nil })
        let card = BareumAccessCard(actions: actions)
        let endpoint = try XCTUnwrap(URL(string: "https://desk.home.example:7453"))
        model.remoteURL = endpoint.absoluteString
        model.networkError = nil
        access.tailnetConnected(endpoint)
        let before = gate.credentials.generation
        var asked = 0
        actions.present = { alert, reply in
            asked += 1
            XCTAssertEqual(alert.buttons.first?.keyEquivalent, "\r")
            reply(false)
        }
        func click(_ command: BareumActions.Command, _ settings: Bool) throws {
            let menu = actions.accessMenu(settingsOnly: settings)
            let i = try XCTUnwrap(menu.items.firstIndex { $0.representedObject as? String == command.rawValue })
            XCTAssertTrue(menu.items[i].isEnabled)
            menu.performActionForItem(at: i)
        }
        card.rotate.onClick?()
        try click(.rotate, false)
        for settings in [false, true] { try click(.require, settings) }
        XCTAssertEqual(asked, 4)
        XCTAssertTrue(gate.required)
        XCTAssertEqual(gate.credentials.generation, before)
        for settings in [false, true] {
            actions.present = { _, reply in reply(true) }
            access.tailnetConnected(endpoint)
            try click(.require, settings)
            XCTAssertFalse(gate.required)
            try click(.tailnet, settings)
            XCTAssertFalse(actions.enabled(.require))
            try click(.tailnet, settings)
            access.tailnetConnected(endpoint)
            XCTAssertTrue(gate.required)
        }
        model.remoteURL = nil
        var refused = false
        actions.present = { alert, reply in
            if alert.buttons.count == 2 { reply(true) }
            else {
                refused = alert.informativeText == BareumAccessError.noTailnet.message(korean: AppLanguage.shared.resolvedCode == "ko")
            }
        }
        try click(.require, true)
        XCTAssertTrue(refused && gate.required)

        for n in 0...2 {
            for ko in [true, false] {
                let alert = BareumActions.Confirmation.rotate.alert(korean: ko, count: n, required: n != 2)
                XCTAssertEqual(alert.buttons.first?.title, ko ? "취소" : "Cancel")
                XCTAssertTrue(alert.informativeText.contains(ko ? "코드가 들어 있는 LAN 링크 · QR"
                                                                : "LAN links and QR codes that contain it"))
                XCTAssertEqual(alert.informativeText.contains(ko ? "바로 끊깁니다" : "right away"), n != 0)
                XCTAssertEqual(alert.informativeText.contains("Tailscale"), n == 2)
            }
        }
        for lane in [BareumLane.tailnet, .lan] {
            guard case .allowed(let admission) = gate.check(lane: lane, ip: "p", login: nil, cookie: lane.digest(gate.credentials)) else { return XCTFail() }
            XCTAssertTrue(gate.complete(admission, session: .init(id: lane.rawValue, lane: lane, ip: "p")))
        }
        let generation = gate.credentials.generation
        XCTAssertEqual(gate.active().count, 2)
        actions.present = { alert, reply in
            XCTAssertTrue(alert.informativeText.contains("2"))
            reply(true)
        }
        card.rotate.onClick?()
        for _ in 0..<100 where !gate.active().isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(gate.active().isEmpty)
        XCTAssertEqual(gate.credentials.generation, generation + 1)
    }
}
#endif
