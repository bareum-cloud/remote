import AppKit

@MainActor
final class BareumOriginalBanner: NSStackView {
    private let panel = NSView()
    private let label = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect = .zero) {
        super.init(frame: frameRect)
        orientation = .vertical
        alignment = .width
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.23).cgColor
        panel.layer?.cornerRadius = 8
        addArrangedSubview(panel)
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(label)
        label.pinEdges(to: panel, horizontal: 12, vertical: 8)
    }

    required init?(coder: NSCoder) { nil }

    func render(_ status: BareumStatus, korean: Bool) {
        let message = status.blockedText(.banner, korean: korean)
        label.stringValue = message ?? ""
        panel.isHidden = message == nil
    }
}
