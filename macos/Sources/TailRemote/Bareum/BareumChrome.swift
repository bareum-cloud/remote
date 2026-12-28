import AppKit
import ServiceManagement

@MainActor
final class BareumChrome: NSObject {
    enum Tab: Int, CaseIterable { case tailscale, direct, devices }
    private weak var owner: HubViewController?
    private weak var share: NSView?
    private weak var devices: NSView?
    private weak var scroll: NSScrollView?
    let actions: BareumActions
    let access: BareumAccessCard
    let original = BareumNotice()
    let notice = BareumNotice()
    let bar: BareumStatusBar
    let devicesTab = HubActionControl()
    private let tabName = HubTheme.makeLabel(size: 11.5, weight: .medium)
    private let count = HubTheme.makeLabel(size: 10, color: .secondaryLabelColor)
    private let badge = ThemedView(pill: true, style: .fill(.labelColor, alpha: 0.07))
    let destination = NSButton()
    let explanation = HubTheme.makeLabel(size: 11, color: .secondaryLabelColor, singleLine: false)
    private let caution = HubTheme.makeLabel(size: 11.5, color: .secondaryLabelColor, singleLine: false)
    let lanWarning = HubTheme.makeStack(orientation: .vertical, alignment: .width, spacing: 12)
    private var approval = false
    var devicesSelected: Bool { actions.devicesSelected }
    #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
    var sampleConnections: [BareumConnection]?
    #endif

    init(_ owner: HubViewController, override: BareumStatus?) {
        self.owner = owner
        actions = BareumActions(model: owner.model, status: { override ?? BareumStatusMonitor.shared.current },
                                window: { [weak owner] in
            if owner?.view.window?.isVisible != true {
                (NSApp.delegate as? AppDelegate)?.showMainWindow(refreshPeers: false)
            }
            return owner?.view.window
        })
        access = BareumAccessCard(actions: actions)
        bar = BareumStatusBar(actions: actions)
        super.init()
        devicesTab.translatesAutoresizingMaskIntoConstraints = false
        devicesTab.wantsLayer = true
        devicesTab.customAccessibilityRole = .radioButton
        devicesTab.layer?.cornerRadius = 6
        devicesTab.onClick = { [weak self] in self?.select(.devices) }
        devicesTab.onAppearance = { ctrl, dark, _ in
            let selected = (ctrl.customAccessibilityValue as? Int) == 1
            let fill = dark ? NSColor.white.withAlphaComponent(0.14) : .controlBackgroundColor
            ctrl.layer?.backgroundColor = (selected ? fill : .clear).cgColor
        }
        badge.addSubview(count)
        count.pinEdges(to: badge, horizontal: 4, vertical: 1)
        let tab = HubTheme.makeStack([tabName, badge], orientation: .horizontal, alignment: .centerY, spacing: 5)
        devicesTab.addSubview(tab)
        tab.pinEdges(to: devicesTab, horizontal: 9, vertical: 4)
        destination.bezelStyle = .inline
        destination.font = .systemFont(ofSize: 11.5)
        destination.contentTintColor = .labelColor
        destination.imagePosition = .imageTrailing
        destination.image = HubTheme.symbolImage("chevron.down", size: 9, weight: .semibold)
        destination.target = self
        destination.action = #selector(choose)
        explanation.preferredMaxLayoutWidth = 464
        caution.preferredMaxLayoutWidth = 406
        let icon = HubTheme.makeSymbolView("exclamationmark.triangle.fill", size: 11, tint: .systemOrange)
        let row = HubTheme.makeStack([icon, caution], orientation: .horizontal, alignment: .centerY, spacing: 7)
        lanWarning.addArrangedSubview(HubTheme.makeDivider())
        lanWarning.addArrangedSubview(row)
        lanWarning.edgeInsets.top = 14
    }

    // 주소 선택 칸이 복사 단추의 폭까지 줄어들지 않도록 두 칸의 남는 폭을 나눈다.
    static func sizeLANPicker(_ picker: NSView, buttons: NSStackView) {
        picker.pinSize(width: 214)
        buttons.addArrangedSubview(HubTheme.makeSpacer(priority: .init(1)))
    }

    func attach(share: NSView, devices: NSView, scroll: NSScrollView) {
        self.share = share
        self.devices = devices
        self.scroll = scroll
    }

    func select(_ tab: Tab) {
        guard let owner else { return }
        owner.directCard.closePortPopover()
        access.conceal()
        actions.devicesSelected = tab == .devices
        if tab != .devices { owner.model.shareTab = tab == .direct ? .direct : .tailscale }
        owner.render(owner.model.makeState(), force: true)
        scroll?.documentView?.scroll(.zero)
    }

    @objc private func choose() {
        let menu = NSMenu()
        for choice in BareumPeerOpen.Destination.allCases {
            let item = menu.addItem(withTitle: choice.title(korean: AppLanguage.shared.resolvedCode == "ko"),
                                    action: #selector(chosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            item.state = BareumPeerOpen.destination() == choice ? .on : .off
        }
        menu.popUp(positioning: nil, at: .zero, in: destination)
    }

    @objc private func chosen(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let choice = BareumPeerOpen.Destination(rawValue: raw) else { return }
        BareumPeerOpen.select(choice)
        setDestination(item.title)
    }

    private func setDestination(_ title: String) {
        destination.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor
        ])
    }

    var devicesTitle: String { AppLanguage.shared.resolvedCode == "ko" ? "다른 기기" : "Other Devices" }
    var emptyText: String {
        AppLanguage.shared.resolvedCode == "ko" ? "다른 Mac에서 Bareum Remote를 켜면 여기에 나타납니다."
                                                 : "Turn on Bareum Remote on another Mac and it appears here."
    }

    func render(_ state: HubState, status: BareumStatus) {
        guard let owner else { return }
        let ko = state.languageCode == "ko"
        var connections = state.bareumConnections
        #if !TAILREMOTE_RELEASE_APP || TAILREMOTE_UI_TEST
        if let sampleConnections { connections = sampleConnections }
        #endif
        let line = BareumStatusLine(status, state: state, connections: connections,
                                    installed: state.remoteURL != nil && state.networkError == nil || TSAccess.isInstalled())
        bar.render(line)
        original.render(body: line.original)
        devices?.isHidden = !devicesSelected
        share?.isHidden = devicesSelected
        tabName.stringValue = devicesTitle
        tabName.textColor = devicesSelected ? .labelColor : .secondaryLabelColor
        tabName.font = .systemFont(ofSize: 11.5, weight: devicesSelected ? .semibold : .medium)
        let online = state.peers.filter(\.available).count
        badge.isHidden = online == 0 || status.phase != .running
        count.stringValue = "\(online)"
        devicesTab.customAccessibilityValue = devicesSelected ? 1 : 0
        devicesTab.customAccessibilityLabel = devicesTitle + (badge.isHidden ? "" : " \(online)")
        devicesTab.refreshAppearance()
        setDestination(BareumPeerOpen.destination().title(korean: ko))
        explanation.stringValue = ko ? "같은 Tailscale 네트워크에서 Bareum Remote가 켜진 기기입니다. 연결을 누르면 그 화면이 열립니다."
                                     : "Devices on your Tailscale network with Bareum Remote running. Click Connect to open that screen."
        let blocked = status.phase == .blocked
        let permissions = !state.screenRecording || !state.accessibility
        let off = state.shareTab == .tailscale && !status.tailnetEnabled
        owner.permissionsBanner.view.isHidden = blocked || !permissions
        owner.shareCard.isHidden = blocked || permissions || off
        if owner.shareCard.isHidden || devicesSelected { owner.directCard.closePortPopover() }
        if blocked {
            let reset = status.needsReview && status.server == .listening
            notice.render(title: ko ? "원격 접속을 닫아 두었습니다" : "Remote access is closed",
                          body: reset ? BareumNotice.resetText(korean: ko) : status.blockReason(korean: ko),
                          blocked: true, action: reset ? (ko ? "새 설정으로 시작…" : "Start with New Settings…") : nil) { [actions] in
                actions.perform(.reset)
            }
        } else if off && !permissions {
            let action = status.phase == .running ? (ko ? "켜기" : "Enable") : nil
            notice.render(body: status.tailnetNotice(error: state.networkError, korean: ko), action: action) { [actions] in
                if !actions.status().tailnetEnabled { actions.perform(.tailnet) }
            }
        } else { notice.render(body: nil) }
        lanWarning.isHidden = state.shareTab != .direct || state.bareumLANPort == nil
        caution.stringValue = ko ? "이 연결은 암호화되지 않습니다. 공용 Wi-Fi에서는 VPN 없이 켜 두지 마세요."
                                 : "This connection is not encrypted. Don’t leave it on over public Wi-Fi without a VPN."
        access.render(state, status: status, hidden: devicesSelected || status.phase != .running)

        let login = owner.launchAtLoginCheckbox
        login.isEnabled = status.loginAllowed
        approval = status.loginAllowed && owner.model.serviceHooks.launchAtLoginStatus() == .requiresApproval
        login.allowsMixedState = approval
        login.contentTintColor = approval ? .systemOrange : nil
        if approval {
            login.state = .mixed
            login.attributedTitle = NSAttributedString(string: ko ? "로그인 시 실행 · 허용 대기" : "Launch at login · Needs approval",
                                                        attributes: [.foregroundColor: NSColor.systemOrange, .font: NSFont.systemFont(ofSize: 12)])
        }
    }

    func openApprovalIfNeeded() -> Bool {
        guard approval, let owner else { return false }
        owner.launchAtLoginCheckbox.state = .mixed
        owner.model.serviceHooks.openLoginItemsSettings()
        return true
    }
}
