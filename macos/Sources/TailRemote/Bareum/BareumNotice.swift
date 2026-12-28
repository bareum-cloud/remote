import AppKit

@MainActor
final class BareumNotice {
    let view = HubTheme.makeCard(warningBanner: true, hasShadow: false)
    private let icon = IconBadge(size: 34, cornerRadius: 9, symbol: "exclamationmark.triangle", symbolSize: 15, tone: .warning)
    private let heading = HubTheme.makeLabel(size: 13, weight: .semibold)
    private let message = HubTheme.makeLabel(size: 12, color: .secondaryLabelColor, singleLine: false)
    let button = ModernButton(variant: .secondary, compact: true)

    init() {
        message.preferredMaxLayoutWidth = 385
        let words = HubTheme.makeStack([heading, message, button], orientation: .vertical, alignment: .leading, spacing: 6)
        let row = HubTheme.makeStack([icon.view, words], orientation: .horizontal, alignment: .top, spacing: 12)
        view.addSubview(row)
        row.pinEdges(to: view, inset: 14)
    }

    nonisolated static func resetText(korean: Bool) -> String {
        korean ? "설정 파일을 읽지 못했습니다. 새 설정으로 시작하면 접속 코드를 새로 만들고 LAN / VPN은 끈 채로 시작합니다. 읽지 못한 파일은 사본으로 남깁니다."
               : "The settings file could not be read. Starting with new settings creates a new access code and leaves LAN / VPN off. A copy of the unreadable file is kept."
    }

    func render(title: String = "", body: String?, blocked: Bool = false, action: String? = nil,
                onClick: (() -> Void)? = nil) {
        view.isHidden = body == nil
        heading.isHidden = title.isEmpty
        heading.stringValue = title
        message.stringValue = body ?? ""
        button.isHidden = action == nil
        button.configure(title: action ?? "")
        button.onClick = onClick
        icon.configure(symbol: blocked ? "lock" : "exclamationmark.triangle", tone: .warningStrong)
        view.style = blocked ? .fill(.systemRed, alpha: 0.10) : .warningBanner
        view.onAppearance = { view, _ in
            view.layer?.borderColor = (blocked ? NSColor.systemRed : NSColor.systemOrange).withAlphaComponent(0.32).cgColor
        }
    }
}
