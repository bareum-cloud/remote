import AppKit
import XCTest
@testable import TailRemote

#if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
extension UITestHarness {
    enum Scene: String, CaseIterable {
        case ready, one, two, open, openConnected, blocked, permissions, lan, lanPortFailed, starting, devices, empty, disabled, approval
    }

    static func connections(_ count: Int, korean: Bool = true) -> [BareumConnection] {
        let date = Date(timeIntervalSince1970: 1_735_362_120)
        return Array([BareumConnection(id: "a", name: korean ? "서재 MacBook Pro" : "Study MacBook Pro", lane: .tailnet, started: date),
                      BareumConnection(id: "b", name: "192.0.2.37", lane: .lan, started: date.addingTimeInterval(480))].prefix(count))
    }

    static func model(_ host: HostController) -> HubViewModel {
        HubViewModel(host: host, onSyncTailnet: { $0() }, onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
    }

    private static func labels(in view: NSView) -> [NSTextField] {
        if let label = view as? NSTextField, !label.isHiddenOrHasHiddenAncestor { return [label] }
        return view.subviews.flatMap { labels(in: $0) }
    }

    // 앱 실행과 서버 없이 시험용 창의 내용만 비트맵으로 그린다. 창을 화면에 올리지 않는다.
    static func offscreen(_ scene: Scene, dark: Bool, korean: Bool, output: URL?) throws {
        let lang = AppLanguage.shared
        let previous = lang.overrideCode
        lang.overrideCode = korean ? "ko" : "en"
        defer { lang.overrideCode = previous }
        let model = model(HostController())
        model.serviceHooks.launchAtLoginStatus = { scene == .approval ? .requiresApproval : .enabled }
        let blocked = scene == .blocked
        let status = BareumStatus(server: scene == .starting ? .starting : .listening, remoteBlocked: blocked || scene == .starting,
                                  original: .init(app: blocked ? .present : .absent, daemon: .absent, serve: .absent),
                                  requireCode: scene != .open && scene != .openConnected,
                                  needsReview: blocked, tailnetEnabled: scene != .disabled && scene != .starting && scene != .lanPortFailed)
        let controller = HubViewController(model: model, bareumStatusOverride: status)
        let win = HubWindow(contentViewController: controller)
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.titlebarSeparatorStyle = .none
        win.isReleasedWhenClosed = false
        win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        defer { win.contentViewController = nil }
        let count = scene == .two ? 2 : (scene == .openConnected || scene == .one ? 1 : 0)
        let chrome = controller.chrome
        chrome.sampleConnections = connections(count, korean: korean)
        let devices = scene == .devices || scene == .empty
        if devices { chrome.select(.devices) }
        let lan = scene == .lan || scene == .lanPortFailed
        let peers = [
            DesktopPeer(id: "desk", name: korean ? "서재 MacBook Pro" : "Study MacBook Pro", available: true,
                        latencyMs: 12, networkPath: "direct", deviceType: "laptop"),
            DesktopPeer(id: "room", name: korean ? "안방 iMac" : "Bedroom iMac", available: false, deviceType: "desktop",
                        lan: [.init(name: "en0", mac: "02:00:00:00:00:01", ip: "192.0.2.5", broadcast: "192.0.2.255", subnet: "192.0.2.0/24")],
                        lastSeen: Date().addingTimeInterval(-10800))
        ]
        let state = HubState(languageCode: lang.resolvedCode, deviceName: korean ? "거실 Mac mini" : "Living Room Mac mini",
                             remoteURL: "https://desk.example:7453", networkError: nil, displayError: nil,
                             screenRecording: scene != .permissions, accessibility: scene != .permissions,
                             launchAtLogin: true, lockScreenAccess: false, connections: count, peers: scene == .empty ? [] : peers,
                             incomingPeerIDs: [], connectingPeerIDs: [], wakingPeerIDs: [], peerWakeFeedback: [:],
                             copiedPeerID: nil, discovering: false, discoveryError: nil, copied: false,
                             directEnabled: lan, bareumLANPort: lan ? BareumIdentity.lanPort : nil,
                             bareumPortChangeFailed: scene == .lanPortFailed, directPort: BareumIdentity.lanPort, directToken: BareumAccess.newCode(replacing: ""),
                             directInterfaces: [.init(name: "en0", address: "192.0.2.24", label: "Wi-Fi · 192.0.2.24")],
                             selectedDirectAddress: "192.0.2.24", directError: scene == .lanPortFailed ? "Port in use" : nil,
                             directCopied: false,
                             shareTab: lan ? .direct : .tailscale, aiCopiedTarget: nil, updaterState: .idle, appVersion: "1.2.2")
        controller.render(state, force: true)
        let natural = ceil(controller.naturalContentHeight())
        let height = max(HubTheme.minHeight, natural)
        XCTAssertLessThanOrEqual(height, HubTheme.maxAutoHeight)
        win.setContentSize(.init(width: HubTheme.windowWidth, height: height))
        win.layoutIfNeeded()
        win.repositionTrafficLights()
        let view = controller.view
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(win.isVisible)
        XCTAssertEqual(view.bounds.width, 500)
        XCTAssertEqual(view.bounds.height, height)
        XCTAssertEqual(chrome.bar.view.frame.height, 31)
        XCTAssertEqual(chrome.access.view.isHidden, devices || blocked || scene == .starting)
        XCTAssertEqual(chrome.original.view.isHidden, !blocked)
        XCTAssertEqual(chrome.bar.sessions.isHidden, count == 0)
        switch scene {
        case .one: XCTAssertEqual(chrome.bar.sessions.title, korean ? "끊기" : "Disconnect")
        case .two: XCTAssertEqual(chrome.bar.sessions.title, korean ? "모두 보기" : "Show All")
        case .openConnected: XCTAssertEqual(chrome.bar.sessions.title, korean ? "1대 접속 중" : "1 connected")
        default: XCTAssertEqual(chrome.bar.sessions.title, "")
        }
        XCTAssertEqual(chrome.lanWarning.isHidden, !lan)
        if scene == .lan {
            XCTAssertEqual(state.bareumLANPort, BareumIdentity.lanPort)
            XCTAssertNotNil(state.directShareURL)
            XCTAssertFalse(status.remoteBlocked)
            XCTAssertFalse(chrome.access.view.isHidden)
        }
        if scene == .starting {
            XCTAssertFalse(chrome.notice.view.isHidden)
            XCTAssertTrue(chrome.notice.button.isHidden)
        }
        if scene == .lanPortFailed {
            let message = BareumStatusLine.portChangeError(korean: korean)
            XCTAssertTrue(chrome.bar.detail.stringValue.contains(message))
            XCTAssertTrue(labels(in: controller.directCard.view).contains { $0.stringValue.contains(message) })
            XCTAssertNotNil(state.directShareURL)
            XCTAssertNotNil(state.directQRURL)
            if case .fill(let color, _, _) = controller.directTabBtn.dot.style {
                XCTAssertEqual(color, .systemGreen)
            } else { XCTFail("LAN 탭에 상태 점이 없습니다") }
        }
        XCTAssertEqual(controller.launchAtLoginCheckbox.state, scene == .approval ? .mixed : .on)
        if scene == .open || scene == .openConnected {
            let attributes = chrome.bar.fix.attributedTitle.attributes(at: 0, effectiveRange: nil)
            XCTAssertEqual(attributes[.foregroundColor] as? NSColor, .white)
            let detail = chrome.bar.detail
            XCTAssertGreaterThanOrEqual(detail.frame.width + 1, detail.intrinsicContentSize.width)
        }
        for button in [chrome.bar.fix, chrome.bar.sessions] where !button.isHidden {
            XCTAssertGreaterThanOrEqual(button.frame.width + 1, button.intrinsicContentSize.width)
        }
        guard let output else { return }
        let canvas = try XCTUnwrap(view.superview)
        let bitmap = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let file = "\(scene.rawValue)-\(dark ? "dark" : "light")-\(lang.resolvedCode).png"
        try data.write(to: output.appendingPathComponent(file))
        XCTAssertFalse(win.isVisible)
    }
}

@MainActor
final class BareumOffscreenTests: XCTestCase {
    func testOffscreenViews() throws {
        _ = NSApplication.shared
        let output = ProcessInfo.processInfo.environment["BAREUM_PREVIEWS"].map { URL(fileURLWithPath: $0) }
        for scene in UITestHarness.Scene.allCases {
            for dark in [true, false] {
                for korean in [true, false] {
                    try autoreleasepool { try UITestHarness.offscreen(scene, dark: dark, korean: korean, output: output) }
                }
            }
        }
    }
}
#endif
