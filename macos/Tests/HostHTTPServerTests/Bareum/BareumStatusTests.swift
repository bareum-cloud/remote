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
        let banner = BareumOriginalBanner()
        for korean in [true, false] {
            for (presence, lan) in [(absent, false), (live, false), (unknown, false), (absent, true)] {
                let status = BareumStatus(original: presence, checkedAt: Date(timeIntervalSince1970: 0))
                for surface in BareumStatus.Surface.allCases {
                    let message = try XCTUnwrap(status.blockedText(surface, korean: korean, lanConfigured: lan))
                    let name = "\(surface), Korean: \(korean), LAN: \(lan)"
                    XCTAssertTrue(message.contains(korean ? "원격 차단" : "Remote blocked"), name)
                    XCTAssertNil(message.range(of: #"준비됨|활성|연결 중|\bready\b|\bactive\b|\bconnecting\b"#,
                                                 options: [.regularExpression, .caseInsensitive]), name)
                    if presence == live { XCTAssertTrue(message.contains(korean ? "원본 실행" : "Original running"), name) }
                    if presence == unknown {
                        XCTAssertTrue(message.contains(korean ? "확인하지 못함" : "Could not verify"), name)
                        if !surface.isCompact {
                            XCTAssertTrue(message.contains(korean ? "Serve 조회 실패" : "Serve query failed"), name)
                        }
                    }
                    if !surface.isCompact { XCTAssertTrue(message.contains("09:00 KST"), name) }
                    if surface == .lanCard && lan {
                        XCTAssertTrue(message.contains(korean ? "LAN 설정 켜짐" : "LAN setting is on"), name)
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
                XCTAssertNotNil(status.loginDisabledText(korean: korean))
                XCTAssertNotNil(status.updatesDisabledText(korean: korean))
                try checkCommands(status)
                banner.render(status, korean: korean)
                XCTAssertFalse(banner.arrangedSubviews[0].isHidden)
                XCTAssertEqual((banner.arrangedSubviews[0].subviews[0] as? NSTextField)?.stringValue,
                               status.blockedText(.banner, korean: korean))
            }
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
                 aiCopiedTarget: nil, updaterState: .idle, appVersion: "1.2.0")
    }

    @MainActor
    private func checkCommands(_ status: BareumStatus) throws {
        let encoded = try JSONEncoder().encode(status)
        for running in [true, false] {
            let commands: [(BareumStatus.Surface, String, [String], Int32)] = [
                (.start, "start", [], 0), (.status, "status", [], running ? 0 : 1),
                (.url, "url", [], 1), (.directOn, "direct", ["on"], 1), (.help, "--help", [], 0)
            ]
            for (surface, command, args, code) in commands {
                var output: [String] = []
                var requests = 0
                var reads = 0
                var launches = 0
                XCTAssertEqual(BareumStatusCommand.run(command, args: args, isRunning: { running }, request: {
                    requests += 1
                    return encoded
                }, read: {
                    reads += 1
                    return status
                }, launch: {
                    launches += 1
                    return 0
                }, emit: { output.append($0) }), code)
                XCTAssertEqual(requests, running ? 1 : 0)
                XCTAssertEqual(reads, running ? 0 : 1)
                XCTAssertEqual(launches, !running && surface == .start ? 1 : 0)
                XCTAssertTrue(output.contains(try XCTUnwrap(status.blockedText(surface, korean: false))))
                if surface == .help { XCTAssertTrue(output.joined().contains("quit it from its own menu")) }
            }
        }
        let unavailable = BareumStatus.readForCommand(running: true, request: { Data() }, read: {
            XCTFail("실행 중인 앱에서 조회가 실패했습니다.")
            return status
        })
        XCTAssertTrue(unavailable.original.hasUnknown)
        XCTAssertEqual(unavailable.original.serveFailure, .hostQueryFailed)
    }

    func testSourceStatusWritersMatchPresentationMatrix() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TailRemote")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: source, includingPropertiesForKeys: nil))
        let auditedWriters = try NSRegularExpression(pattern:
            #"\bblockedText\(\.[A-Za-z]+|surface = \.[A-Za-z]+|"#
            + #""(?:status|menu|share|direct|devices)\.[A-Za-z.]+"|\b(?:loginDisabledText|updatesDisabledText|alertText)\("#
            + #"|(?:Status:   (?:Not running|Ready|Action required)|Tailscale HTTPS URL is not ready yet)"#)
        var found: [String: Int] = [:]
        for case let url as URL in files where url.pathExtension == "swift" {
            guard !["AppLanguageStrings.swift", "UITestHarness.swift"].contains(url.lastPathComponent) else { continue }
            let contents = try String(contentsOf: url, encoding: .utf8)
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
        let cli: Set<BareumStatus.Surface> = [.start, .status, .url, .directOn, .help]
        for surface in BareumStatus.Surface.allCases {
            let prefix = cli.contains(surface) ? "surface = ." : "blockedText(."
            expected[prefix + surface.rawValue] = surface == .menuTitle ? 2 : 1
        }
        let localizationUses = [
            "devices.connect": 3, "devices.connected": 2, "devices.controlling": 1, "devices.emptySub": 1,
            "devices.emptyTitle": 1, "devices.errorTitle": 1, "devices.looking": 1, "devices.offline": 2,
            "devices.online": 1, "devices.show": 2, "devices.title": 2, "devices.wake": 3,
            "devices.wakeFailed": 1, "devices.wakeNoRelay": 1, "devices.wakeSentVia": 1,
            "direct.active": 1, "direct.inactive": 1, "direct.noInterface": 1, "direct.portApply": 1,
            "direct.portHint": 2, "direct.portInvalid": 1, "direct.portTitle": 3, "direct.portTooltip": 1,
            "direct.rotateHelp": 2, "direct.title": 1, "menu.checkUpdates": 3, "menu.connectTailscale": 1,
            "menu.connected": 1, "menu.controlling": 1, "menu.local": 1, "menu.looking": 1, "menu.noPeers": 2,
            "menu.open": 1, "menu.quit": 2, "menu.unavailable": 1, "menu.updateAvailable": 2,
            "share.connecting": 1, "share.copied": 4, "share.copyLink": 2, "share.scanOrCopy": 1, "share.title": 1,
            "status.connected": 1, "status.offline": 1, "status.ready": 1, "status.setupNeeded": 1
        ]
        for (key, count) in localizationUses { expected["\"\(key)\""] = count }
        expected["loginDisabledText("] = 2
        expected["updatesDisabledText("] = 2
        expected["alertText("] = 3
        XCTAssertEqual(found, expected)
    }

    @MainActor
    func testPollingUpdatesWithoutAWindow() async {
        let first = BareumOriginalPresence(app: .present, daemon: .absent, serve: .absent)
        let second = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .unknown)
        var readings = [first, second]
        let monitor = BareumStatusMonitor(read: { BareumStatus(original: readings.isEmpty ? second : readings.removeFirst(), checkedAt: Date()) })
        let changed = expectation(description: "처음 확인한 뒤 창 없이 다시 확인한다")
        monitor.start(interval: .milliseconds(20)) { status in
            if status.original == second { changed.fulfill() }
        }
        await fulfillment(of: [changed], timeout: 1)
        monitor.stop()
        XCTAssertEqual(monitor.current.original, second)
        XCTAssertNotNil(monitor.current.checkedAt)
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
}
