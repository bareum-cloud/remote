import AppKit

@MainActor
final class BareumAccessCard {
    let view: NSStackView
    private let title = HubTheme.makeLabel(size: 12, weight: .semibold, color: .secondaryLabelColor)
    private let icon = IconBadge(size: 40, cornerRadius: 11, symbol: "key", symbolSize: 16, tone: .accent)
    private let value = HubTheme.makeLabel(size: 17, weight: .medium, monospaced: true)
    private let hint = HubTheme.makeLabel(size: 11.5, color: .secondaryLabelColor, singleLine: false)
    private let eye = NSButton()
    let copy = ModernButton(variant: .secondary, compact: true)
    let rotate = ModernButton(variant: .secondary, compact: true)
    let more = ModernButton(variant: .secondary, compact: true, leadingSymbol: "ellipsis")
    private var shown = false
    private var code = ""
    private var korean = false

    init(actions: BareumActions) {
        let card = HubTheme.makeCard()
        view = HubTheme.makeStack([title, card], orientation: .vertical, alignment: .width, spacing: 9)
        eye.isBordered = false
        eye.contentTintColor = .secondaryLabelColor
        eye.target = self
        eye.action = #selector(toggle)
        eye.pinSize(width: 21, height: 21)
        hint.preferredMaxLayoutWidth = 184
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        value.setContentHuggingPriority(.required, for: .horizontal)
        let codeRow = HubTheme.makeStack([value, eye], orientation: .horizontal, alignment: .centerY, spacing: 6)
        let info = HubTheme.makeStack([codeRow, hint], orientation: .vertical, alignment: .leading, spacing: 3)
        let buttons = HubTheme.makeStack([copy, rotate, more], orientation: .horizontal, alignment: .centerY, spacing: 6)
        let row = HubTheme.makeStack([icon.view, info, HubTheme.makeSpacer(), buttons],
                                     orientation: .horizontal, alignment: .centerY, spacing: 10)
        card.addSubview(row)
        row.pinEdges(to: card, horizontal: 16, vertical: 17)
        copy.onClick = { actions.perform(.copyCode) }
        rotate.onClick = { actions.perform(.rotate) }
        more.onClick = { [weak more] in
            guard let more else { return }
            actions.accessMenu(settingsOnly: true).popUp(positioning: nil, at: .zero, in: more)
        }
    }

    func render(_ state: HubState, status: BareumStatus, hidden: Bool) {
        view.isHidden = hidden
        let next = hidden ? "" : state.directToken
        if hidden || !DirectNetworkConfig.constantTimeEqual(code, next) { shown = false }
        code = next
        korean = state.languageCode == "ko"
        updateCode()
        title.stringValue = korean ? "접속 코드" : "Access Code"
        copy.configure(title: korean ? "복사" : "Copy")
        copy.isEnabled = !code.isEmpty
        rotate.configure(title: korean ? "새로 만들기…" : "New Code…")
        more.toolTip = korean ? "접속 설정" : "Access Settings"
        more.customAccessibilityLabel = more.toolTip
        icon.configure(symbol: "key", tone: status.requireCode ? .accent : .warningStrong)
        hint.textColor = status.requireCode ? .secondaryLabelColor : .systemOrange
        hint.stringValue = status.requireCode ? (korean ? "처음 접속할 때 넣는 코드" : "Entered the first time a device connects")
                                              : (korean ? "LAN / VPN 접속에만 사용 중" : "Used for LAN / VPN only")
    }

    func conceal() {
        shown = false
        updateCode()
    }

    @objc private func toggle() {
        shown.toggle()
        updateCode()
    }

    private func updateCode() {
        value.attributedStringValue = NSAttributedString(string: shown ? code : "••••••", attributes: [.kern: 2])
        eye.image = HubTheme.symbolImage(shown ? "eye.slash" : "eye", size: 13)
        eye.toolTip = shown ? (korean ? "숨기기" : "Hide") : (korean ? "보기" : "Show")
        eye.setAccessibilityLabel(eye.toolTip)
    }
}
