import AppKit
import XCTest
@testable import TailRemote

@MainActor
final class BareumClipboardTests: XCTestCase {
    // 접속 코드와 LAN 링크를 카드와 앱 메뉴에서 각각 복사해 확인한다.
    func testEveryCopyOfTheCodeIsConcealedAndNotBroadcast() throws {
        let code = BareumAccess.newCode(replacing: "")
        let board = NSPasteboard.withUniqueName()
        let previous = BareumClipboard.board
        BareumClipboard.board = board
        defer { BareumClipboard.board = previous; board.releaseGlobally() }
        let transfer = PlatformTransfer()
        transfer.pasteboard = board
        var frames = [Data]()
        transfer.onClipboardEvent = { frames.append($0) }

        _ = NSApplication.shared
        let host = HostController()
        let model = HubViewModel(host: host, onSyncTailnet: { $0() }, onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
        let previousTab = model.shareTab
        defer { model.shareTab = previousTab }
        model.shareTab = .direct
        model.screenRecording = true
        model.accessibility = true
        model.directEnabled = true
        model.bareumLANPort = BareumIdentity.lanPort
        model.directToken = code
        model.directInterfaces = [.init(name: "en0", address: "192.0.2.4", label: "LAN")]
        let controller = HubViewController(model: model, bareumStatusOverride: BareumStatus(server: .listening, remoteBlocked: false))
        _ = controller.view
        let card = controller.chrome.access
        let previousMenu = NSApp.mainMenu
        let previousWindowsMenu = NSApp.windowsMenu
        defer { NSApp.mainMenu = previousMenu; NSApp.windowsMenu = previousWindowsMenu }
        AppDelegate.installMainMenu(on: NSApp)
        let menus = BareumMenus(host: host, show: {}, update: {}, connect: {})
        menus.install(controller)
        let menu = try XCTUnwrap(NSApp.mainMenu?.items.compactMap(\.submenu).first { group in
            group.items.contains { $0.representedObject as? String == "copyCode" }
        })
        menus.menuNeedsUpdate(menu)
        let copyCode = try XCTUnwrap(menu.items.firstIndex { $0.representedObject as? String == "copyCode" })
        let copyLink = try XCTUnwrap(menu.items.firstIndex { $0.representedObject as? String == "copyLink" })
        XCTAssertTrue(menu.items[copyCode].isEnabled)
        XCTAssertTrue(menu.items[copyLink].isEnabled)
        func buttons(in view: NSView) -> [ModernButton] {
            if let button = view as? ModernButton { return [button] }
            return view.subviews.flatMap { buttons(in: $0) }
        }
        let linkTitle = AppLanguage.shared.t("share.copyLink")
        let copyLANCard = try XCTUnwrap(buttons(in: controller.directCard.view).first {
            $0.accessibilityLabel() == linkTitle && !$0.isHiddenOrHasHiddenAncestor
        })
        XCTAssertTrue(copyLANCard.isEnabled)
        func checkCopy(_ expected: String, _ action: () -> Void) {
            board.clearContents()
            transfer.pollPasteboard()
            frames.removeAll()
            action()
            XCTAssertTrue(board.string(forType: .string) == expected)
            XCTAssertTrue(board.types?.contains(BareumClipboard.concealed) == true)
            transfer.pollPasteboard()
            XCTAssertEqual(frames.count, 0)
            XCTAssertTrue(transfer.clipboardText() == "")
        }
        checkCopy(code) { card.copy.performPrimaryAction() }
        checkCopy(code) { menu.performActionForItem(at: copyCode) }
        let shortLink = "http://192.0.2.4:7454/t/\(code)"
        checkCopy(shortLink) { copyLANCard.performPrimaryAction() }
        checkCopy(shortLink) { menu.performActionForItem(at: copyLink) }

        let legacyCode = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        model.directToken = legacyCode
        let legacyLink = "http://192.0.2.4:7454/?token=\(legacyCode)"
        checkCopy(legacyLink) { copyLANCard.performPrimaryAction() }
        checkCopy(legacyLink) { menu.performActionForItem(at: copyLink) }
        // 숨김 표시가 없는 글은 여전히 보낸다. 감시가 멈춰서 통과한 것이 아니다.
        board.clearContents()
        board.setString("plain", forType: .string)
        transfer.pollPasteboard()
        XCTAssertEqual(frames.count, 1)
    }

    func testLANShareAndQRURLsUseSelectedAddressAndCurrentCode() {
        let model = HubViewModel(host: HostController(), onSyncTailnet: { $0() }, onOpenPeer: { _ in },
                                 onPeersUpdated: { _ in }, readRecent: { [:] })
        model.directEnabled = true
        model.directPort = 7554
        model.bareumLANPort = 7554
        model.directInterfaces = [.init(name: "en0", address: "192.0.2.4", label: "Wi-Fi"),
                                  .init(name: "en1", address: "192.0.2.5", label: "LAN")]
        model.selectedDirectAddress = "192.0.2.5"

        func check(_ share: String?, _ qr: String?) {
            let state = model.makeState()
            XCTAssertTrue(model.directShareURL == share)
            XCTAssertTrue(model.directQRURL == qr)
            XCTAssertTrue(state.directShareURL == share)
            XCTAssertTrue(state.directQRURL == qr)
        }

        let code = BareumAccess.newCode(replacing: "")
        model.directToken = code
        check("http://192.0.2.5:7554/t/\(code)", "HTTP://192.0.2.5:7554/T/\(code)")
        let rotated = BareumAccess.newCode(replacing: code)
        model.directToken = rotated
        check("http://192.0.2.5:7554/t/\(rotated)", "HTTP://192.0.2.5:7554/T/\(rotated)")

        model.selectedDirectAddress = "192.0.2.99"
        let legacyCode = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        model.directToken = legacyCode
        let legacyLink = "http://192.0.2.4:7554/?token=\(legacyCode)"
        check(legacyLink, legacyLink)
        model.bareumLANPort = nil
        check(nil, nil)
        model.bareumLANPort = 7554
        model.directToken = ""
        check(nil, nil)
        model.directToken = code
        model.directInterfaces = []
        check(nil, nil)
    }
}
