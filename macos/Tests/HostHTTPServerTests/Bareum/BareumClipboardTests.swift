import AppKit
import XCTest
@testable import TailRemote

@MainActor
final class BareumClipboardTests: XCTestCase {
    // 창의 실제 단추와 LAN 링크 복사를 눌러 따로 만든 클립보드로 확인한다.
    func testEveryCopyOfTheCodeIsConcealedAndNotBroadcast() throws {
        let code = "A3K9M7"
        let board = NSPasteboard.withUniqueName()
        let previous = BareumClipboard.board
        BareumClipboard.board = board
        defer { BareumClipboard.board = previous; board.releaseGlobally() }
        let transfer = PlatformTransfer()
        transfer.pasteboard = board
        var frames = [Data]()
        transfer.onClipboardEvent = { frames.append($0) }

        let model = HubViewModel(host: HostController(), onSyncTailnet: { $0() }, onOpenPeer: { _ in }, onPeersUpdated: { _ in }, readRecent: { [:] })
        model.directEnabled = true
        model.directToken = code
        model.directInterfaces = [.init(name: "en0", address: "192.0.2.4", label: "LAN")]
        let view = BareumViews(frame: .zero)
        view.render(model, state: model.makeState(), status: BareumStatus(server: .listening, remoteBlocked: false), korean: true)
        func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
        let copy = try XCTUnwrap(buttons(view).first { $0.title == "복사" })

        for action in [{ copy.performClick(nil) }, { model.copyDirectURL() }] {
            board.clearContents()
            transfer.pollPasteboard()
            frames.removeAll()
            action()
            XCTAssertTrue(board.string(forType: .string)?.contains(code) == true)
            XCTAssertTrue(board.types?.contains(BareumClipboard.concealed) == true)
            transfer.pollPasteboard()
            XCTAssertEqual(frames.count, 0)
            XCTAssertEqual(transfer.clipboardText(), "")
        }
        // 숨김 표시가 없는 글은 여전히 보낸다. 감시가 멈춰서 통과한 것이 아니다.
        board.clearContents()
        board.setString("plain", forType: .string)
        transfer.pollPasteboard()
        XCTAssertEqual(frames.count, 1)
    }
}
