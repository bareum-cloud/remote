import AppKit

// 접속 코드가 든 글은 이 함수로만 복사한다. 숨김 표시가 있으면 클립보드 감시가 연결된 화면으로 보내지 않는다.
@MainActor
enum BareumClipboard {
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static var board = NSPasteboard.general

    static func copySecret(_ text: String) {
        let item = NSPasteboardItem()
        item.setData(Data(), forType: concealed)
        item.setString(text, forType: .string)
        board.clearContents()
        board.writeObjects([item])
    }
}
