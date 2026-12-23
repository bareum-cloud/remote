import AppKit

@MainActor
final class BareumViews: NSStackView {
    private weak var model: HubViewModel?
    private var korean = false
    private var shown = false
    private var lastCode = ""
    private let code = NSTextField(labelWithString: "")
    private let show = NSButton()
    private let copyCode = NSButton()
    private let rotate = NSButton()
    private let require = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let warning = NSTextField(wrappingLabelWithString: "")
    private let sessions = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .vertical
        alignment = .width
        spacing = 8
        code.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
        for (button, action) in [(show,#selector(toggle)),(copyCode,#selector(copyValue)),
                                 (rotate,#selector(generate)),(require,#selector(changePolicy))] {
            button.target = self
            button.action = action
            if button !== require { button.bezelStyle = .rounded }
        }
        warning.textColor = .systemOrange
        addArrangedSubview(HubTheme.makeStack([code, show, copyCode, rotate], orientation: .horizontal,
                                              alignment: .centerY, spacing: 6))
        addArrangedSubview(require)
        addArrangedSubview(warning)
        sessions.orientation = .vertical
        sessions.alignment = .width
        addArrangedSubview(sessions)
    }

    required init?(coder: NSCoder) { nil }

    func render(_ model: HubViewModel, state: HubState, status: BareumStatus, korean: Bool) {
        self.model = model
        self.korean = korean
        isHidden = status.remoteBlocked
        guard !isHidden else { shown = false; lastCode = ""; code.stringValue = ""; return }
        let tailnet = state.shareTab == .tailscale
        if !DirectNetworkConfig.constantTimeEqual(lastCode, state.directToken) { shown = false }
        lastCode = state.directToken
        updateCode()
        copyCode.title = korean ? "복사" : "Copy"
        rotate.title = korean ? "새로 만들기" : "New code"
        require.title = korean ? "테일넷 접속 코드 요구" : "Require code on tailnet"
        require.state = status.requireCode ? .on : .off
        require.isHidden = !tailnet
        warning.stringValue = status.accessWarning(tailnet: tailnet, lanError: state.directError != nil, korean: korean)
        warning.isHidden = warning.stringValue.isEmpty
        for view in sessions.arrangedSubviews { view.removeFromSuperview() }
        let active = model.bareumAccess?.gate.active() ?? []
        sessions.isHidden = active.isEmpty
        let time = DateFormatter()
        time.timeZone = TimeZone(identifier: "Asia/Seoul")
        time.dateFormat = "MM-dd HH:mm 'KST'"
        for session in active {
            let name = model.bareumAccess?.title(session) ?? session.ip
            let lane = session.lane == .lan ? "LAN" : "Tailscale"
            let label = NSTextField(wrappingLabelWithString: "\(lane) · \(name) · \(time.string(from: session.started))")
            let button = NSButton(title: korean ? "끊기" : "Disconnect", target: self, action: #selector(disconnect(_:)))
            button.identifier = .init(session.id)
            sessions.addArrangedSubview(HubTheme.makeStack([label, button], orientation: .horizontal, alignment: .centerY, spacing: 6))
        }
        if !active.isEmpty {
            sessions.addArrangedSubview(NSTextField(wrappingLabelWithString: korean
                ? "다시 못 들어오게 하려면 접속 코드를 새로 만드세요."
                : "Generate a new code to prevent reconnection."))
        }
    }

    private func updateCode() {
        code.stringValue = shown ? lastCode : "••••••"
        show.title = shown ? (korean ? "숨기기" : "Hide") : (korean ? "보기" : "Show")
    }

    @objc private func toggle() { shown.toggle(); updateCode() }
    @objc private func copyValue() {
        guard !lastCode.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastCode, forType: .string)
    }

    private func confirm(_ text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = text
        alert.addButton(withTitle: korean ? "취소" : "Cancel")
        alert.addButton(withTitle: korean ? "계속" : "Continue")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @objc private func generate() {
        guard confirm(korean ? "모든 원격 연결이 끊기고, 코드를 저장한 기기는 새 코드를 넣어야 합니다."
                      : "All remote sessions will end. Saved codes must be replaced.") else { return }
        model?.bareumAccess?.rotate { [weak self] ok in if !ok { self?.saveError() } }
    }

    private func saveError() {
        let alert = NSAlert()
        alert.messageText = korean ? "접속 설정을 저장하지 못했습니다." : "Could not save access settings."
        alert.runModal()
    }

    @objc private func changePolicy() {
        let enabled = require.state == .on
        require.state = enabled ? .off : .on
        if !enabled && !confirm(korean ? "테일넷의 모든 기기가 암호 없이 이 컴퓨터를 조작할 수 있습니다."
                               : "Every device on the tailnet will be able to control this Mac without a code.") { return }
        do { try model?.bareumAccess?.setRequired(enabled) } catch { saveError() }
    }

    @objc private func disconnect(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        model?.bareumAccess?.gate.disconnect(id)
        model?.refreshLocal()
    }
}
