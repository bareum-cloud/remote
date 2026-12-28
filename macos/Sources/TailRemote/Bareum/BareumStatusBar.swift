import AppKit

extension BareumStatusLine.Tone {
    var color: NSColor {
        switch self {
        case .orange, .amber: return .systemOrange
        case .red: return .systemRed
        case .gray: return .secondaryLabelColor
        case .blue: return .systemBlue
        case .green: return .systemGreen
        }
    }
}

@MainActor
final class BareumStatusBar {
    static let height: CGFloat = 31
    let view = ThemedView()
    let title = HubTheme.makeLabel(size: 11.5, weight: .semibold)
    let detail = HubTheme.makeLabel(size: 11.5, color: .secondaryLabelColor)
    private let dot = HubTheme.makeDot(size: 7, color: .systemGreen)
    private let warning = HubTheme.makeSymbolView("exclamationmark.triangle.fill", size: 11, tint: .systemOrange)
    final class SmallButton: NSButton {
        override var intrinsicContentSize: NSSize {
            let width = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 11)]).width
            return NSSize(width: ceil(width) + 14, height: 21)
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            refresh()
        }

        func refresh() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = (bezelColor ?? NSColor.labelColor.withAlphaComponent(0.08)).cgColor
                layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.1).cgColor
            }
            invalidateIntrinsicContentSize()
        }
    }

    let fix = SmallButton()
    let sessions = SmallButton()
    private let actions: BareumActions
    private var displayedDisconnectID: String?
    var connect: (() -> Void)?
    private let divider = HubTheme.makeDivider()

    init(actions: BareumActions) {
        self.actions = actions
        for button in [fix, sessions] {
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 6
            button.layer?.borderWidth = 1
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11, weight: .medium)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.target = self
        }
        title.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.init(750), for: .horizontal)
        detail.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        let row = HubTheme.makeStack([dot, warning, title, detail, HubTheme.makeSpacer(priority: .init(1)), sessions, fix],
                                     orientation: .horizontal, alignment: .centerY, spacing: 6)
        view.addSubview(row)
        view.addSubview(divider)
        view.pinSize(height: Self.height)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            divider.topAnchor.constraint(equalTo: view.topAnchor),
            divider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func attach(to parent: NSView) -> NSLayoutYAxisAnchor {
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
        return view.topAnchor
    }

    func render(_ line: BareumStatusLine) {
        let urgent = line.tone == .orange || line.tone == .red
        let color = line.tone.color
        view.style = urgent ? .fill(color, alpha: 0.15) : .fill(.black, lightAlpha: 0.035, darkAlpha: 0.13)
        dot.style = .fill(color)
        dot.isHidden = line.tone == .orange
        warning.isHidden = !dot.isHidden
        title.stringValue = line.title
        title.textColor = urgent ? color : .labelColor
        detail.isHidden = line.detail.isEmpty
        let compact = !line.korean && line.fix == .require && line.sessionButton == nil
        detail.stringValue = "· " + (compact ? "Any Tailscale device can take control" : line.detail)
        view.toolTip = line.text
        sessions.isHidden = line.sessionButton == nil
        sessions.title = line.sessionButtonTitle ?? ""
        if case .disconnect(let id) = line.sessionButton {
            displayedDisconnectID = id
            sessions.action = #selector(disconnectDisplayedSession)
        } else {
            displayedDisconnectID = nil
            sessions.action = #selector(list)
        }
        fix.isHidden = line.fix == nil
        fix.attributedTitle = NSAttributedString(string: line.fixTitle ?? "", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: line.fix == .require ? NSColor.white : NSColor.labelColor
        ])
        fix.bezelColor = line.fix == .require ? .systemOrange : nil
        fix.refresh()
        sessions.refresh()
        fix.action = line.fix == .require ? #selector(requireCode) : #selector(reconnect)
    }

    @objc private func requireCode() {
        if !actions.status().requireCode { actions.perform(.require) }
    }
    @objc private func reconnect() { connect?() }

    @objc private func disconnectDisplayedSession() {
        guard let id = displayedDisconnectID else { return }
        actions.model.bareumAccess?.disconnect(id)
    }

    @objc private func list() {
        let menu = BareumMenus.connections(BareumConnection.current(actions.model.bareumAccess), required: actions.status().requireCode,
                                           target: self, selector: #selector(disconnect(_:)))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sessions.bounds.maxY), in: sessions)
    }

    @objc private func disconnect(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        actions.model.bareumAccess?.disconnect(id)
    }
}
