import AppKit
import XCTest
@testable import TailRemote

@MainActor
final class BareumClipboardTests: XCTestCase {
    // 창의 실제 단추와 LAN 링크 복사를 눌러 따로 만든 클립보드로 확인한다.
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
        model.directEnabled = true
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
        let copy = try XCTUnwrap(menu.items.firstIndex { $0.representedObject as? String == "copyCode" })
        XCTAssertTrue(menu.items[copy].isEnabled)
        for (i, action) in [{ card.copy.performPrimaryAction() }, { menu.performActionForItem(at: copy) }, { model.copyDirectURL() }].enumerated() {
            board.clearContents()
            transfer.pollPasteboard()
            frames.removeAll()
            action()
            let copied = try XCTUnwrap(board.string(forType: .string))
            XCTAssertTrue(i == 2 ? copied == "http://192.0.2.4:7454" : copied == code)
            XCTAssertTrue(model.makeState().directQRURL == "http://192.0.2.4:7454")
            XCTAssertTrue(board.types?.contains(BareumClipboard.concealed) == true)
            transfer.pollPasteboard()
            XCTAssertEqual(frames.count, 0)
            XCTAssertTrue(transfer.clipboardText() == "")
        }
        // 숨김 표시가 없는 글은 여전히 보낸다. 감시가 멈춰서 통과한 것이 아니다.
        board.clearContents()
        board.setString("plain", forType: .string)
        transfer.pollPasteboard()
        XCTAssertEqual(frames.count, 1)
    }
}
