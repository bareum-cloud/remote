import AppKit

@MainActor
final class BareumMenus: NSObject, NSMenuDelegate {
    private let host: HostController
    private weak var chrome: BareumChrome?
    private weak var accessMenu: NSMenu?
    private let show: () -> Void
    private let update: () -> Void
    private let connect: () -> Void
    private var korean: Bool { AppLanguage.shared.resolvedCode == "ko" }

    init(host: HostController, show: @escaping () -> Void, update: @escaping () -> Void, connect: @escaping () -> Void) {
        self.host = host
        self.show = show
        self.update = update
        self.connect = connect
    }

    func install(_ controller: HubViewController?) {
        guard let vc = controller, chrome !== vc.chrome,
              let menu = NSApp.mainMenu, let app = menu.items.first?.submenu else { return }
        chrome = vc.chrome
        vc.chrome.bar.connect = connect
        let ko = korean
        let about = app.insertItem(withTitle: ko ? "Bareum Remote 정보" : "About Bareum Remote",
                                   action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "", at: 0)
        about.target = NSApp
        if vc.model.updater.updatesConfigured {
            app.insertItem(withTitle: AppLanguage.t("menu.checkUpdates"), action: #selector(check), keyEquivalent: "", at: 1).target = self
        }
        app.insertItem(.separator(), at: app.numberOfItems - 1)
        func group(_ title: String, _ submenu: NSMenu = NSMenu()) -> NSMenu {
            let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            submenu.title = title
            item.submenu = submenu
            return submenu
        }
        let access = group(ko ? "접속" : "Access", vc.chrome.actions.accessMenu(settingsOnly: false))
        accessMenu = access
        access.delegate = self
        let view = group(ko ? "보기" : "View")
        for (i, title) in ["Tailscale", "LAN / VPN", vc.chrome.devicesTitle].enumerated() {
            let item = view.addItem(withTitle: title, action: #selector(selectTab(_:)), keyEquivalent: "\(i+1)")
            item.target = self
            item.tag = i
        }
        view.addItem(.separator())
        view.addItem(withTitle: ko ? "새로 고침" : "Refresh", action: #selector(refresh), keyEquivalent: "r").target = self
        let windows = group(ko ? "윈도우" : "Window")
        windows.addItem(withTitle: ko ? "최소화" : "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: ko ? "닫기" : "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windows
        if BareumIdentity.helpURL != nil {
            let help = group(ko ? "도움말" : "Help")
            help.addItem(withTitle: ko ? "Bareum Remote 도움말" : "Bareum Remote Help", action: #selector(openHelp), keyEquivalent: "?").target = self
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === accessMenu, let chrome else { return }
        let fresh = chrome.actions.accessMenu(settingsOnly: false)
        for (item, next) in zip(menu.items, fresh.items) {
            item.isEnabled = next.isEnabled
            item.state = next.state
        }
    }

    @objc private func check() { update() }
    @objc private func openHelp() { BareumIdentity.openTroubleshooting?() }
    @objc private func selectTab(_ item: NSMenuItem) {
        guard let tab = BareumChrome.Tab(rawValue: item.tag) else { return }
        show()
        chrome?.select(tab)
    }
    @objc private func refresh() { show(); chrome?.actions.model.refreshPeers() }

    private func line(_ status: BareumStatus) -> BareumStatusLine {
        let permissions = PlatformPermissions.status()
        return BareumStatusLine(status, korean: korean, connections: BareumConnection.current(host.bareumAccess),
                                permissions: ["screen", "control"].filter { permissions[$0] != true }.count,
                                online: host.access != nil, error: host.networkError,
                                lan: host.directConfig.enabled, lanFailed: host.directError != nil,
                                installed: host.access != nil || TSAccess.isInstalled())
    }

    func render(_ item: NSStatusItem, status: BareumStatus) -> Bool {
        let current = line(status)
        let tooltip = [current.text, current.countTitle, current.original].compactMap { $0 }.joined(separator: "\n")
        let changed = item.button?.toolTip != tooltip
        let warning = status.original.hasPresence ? (korean ? "경고" : "Warning") : nil
        item.button?.title = status.blockedText(.menuTitle, korean: korean) ?? current.countTitle ?? warning ?? ""
        item.button?.toolTip = tooltip
        return changed
    }

    func header(_ menu: NSMenu, status: BareumStatus) {
        let current = line(status)
        let item = menu.addItem(withTitle: current.text, action: nil, keyEquivalent: "")
        let dot = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { _ in
            current.tone.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 8, height: 8)).fill()
            return true
        }
        item.image = dot
        if let count = current.countTitle {
            let list = menu.addItem(withTitle: count + (korean ? " · 연결 끊기" : " · Disconnect"), action: nil, keyEquivalent: "")
            list.submenu = Self.connections(current.connections, required: status.requireCode, target: self, selector: #selector(disconnect(_:)))
        }
        if let message = current.original { menu.addItem(withTitle: message, action: nil, keyEquivalent: "") }
        if status.phase == .running {
            menu.addItem(.separator())
            menu.addItem(withTitle: korean ? "다른 기기" : "Other Devices", action: nil, keyEquivalent: "")
        }
    }

    static func connections(_ sessions: [BareumConnection], required: Bool, target: AnyObject, selector: Selector) -> NSMenu {
        let ko = AppLanguage.shared.resolvedCode == "ko"
        let menu = NSMenu()
        menu.addItem(withTitle: ko ? "지금 접속한 기기" : "Connected devices", action: nil, keyEquivalent: "")
        for session in sessions {
            let lane = session.lane == .lan ? "LAN / VPN" : "Tailscale"
            let title = (ko ? "끊기" : "Disconnect") + " · \(session.name) · \(lane) · \(session.time)"
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = target
            item.representedObject = session.id
        }
        menu.addItem(.separator())
        let hint = required ? (ko ? "다시 들어오지 못하게 하려면 접속 코드를 새로 만드세요." : "Create a new code to prevent reconnection.")
                            : (ko ? "코드 요구를 켜고 접속 코드를 새로 만드세요." : "Require a code and create a new one to prevent reconnection.")
        menu.addItem(withTitle: hint, action: nil, keyEquivalent: "")
        return menu
    }

    @objc private func disconnect(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        host.bareumAccess?.disconnect(id)
    }
}
