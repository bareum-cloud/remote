import AppKit

@MainActor
final class BareumActions: NSObject {
    enum Command: String { case copyLink, copyCode, rotate, tailnet, require, lan, disconnect, reset }
    enum Confirmation {
        case rotate, open, reset

        @MainActor
        func alert(korean ko: Bool, count: Int, required: Bool) -> NSAlert {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.addButton(withTitle: ko ? "취소" : "Cancel").keyEquivalent = "\r"
            let accept: String
            switch self {
            case .rotate:
                alert.messageText = ko ? "접속 코드를 새로 만들까요?" : "Create a new access code?"
                var body = [String]()
                if count > 0 {
                    body.append(ko ? "지금 접속해 있는 기기 \(count)대의 연결이 바로 끊깁니다."
                                   : "\(count) connected device\(count == 1 ? "" : "s") will be disconnected right away.")
                }
                body.append(ko ? "이 Mac을 저장해 둔 Bareum Remote Viewer와 브라우저는 새 코드를 다시 넣어야 합니다."
                               : "Bareum Remote Viewer and browsers that saved this Mac must enter the new code.")
                body.append(ko ? "이전 코드와, 코드가 들어 있는 LAN 링크 · QR은 더는 쓸 수 없습니다."
                               : "The old code, and LAN links and QR codes that contain it, stop working.")
                if !required {
                    body.append(ko ? "Tailscale에서는 코드 없이 다시 들어올 수 있습니다. 막으려면 코드 요구를 켜세요."
                                   : "Devices can reconnect over Tailscale without a code. Require a code to prevent this.")
                }
                alert.informativeText = body.joined(separator: "\n\n")
                accept = ko ? "새로 만들기" : "Create New Code"
            case .open:
                alert.messageText = ko ? "Tailscale 접속에 코드를 요구하지 않을까요?" : "Stop requiring a code over Tailscale?"
                alert.informativeText = ko ? "같은 Tailscale 네트워크의 모든 기기가 접속 코드 없이 이 Mac을 조작할 수 있습니다. LAN / VPN 접속은 계속 코드를 요구합니다."
                                           : "Every device on your Tailscale network will be able to control this Mac without the access code. LAN / VPN connections still require it."
                accept = ko ? "코드 없이 열기" : "Open Without Code"
            case .reset:
                alert.messageText = ko ? "새 설정으로 시작할까요?" : "Start with new settings?"
                alert.informativeText = BareumNotice.resetText(korean: ko)
                accept = ko ? "새 설정으로 시작" : "Start with New Settings"
            }
            alert.addButton(withTitle: accept).hasDestructiveAction = true
            return alert
        }
    }

    nonisolated static func lanURL(ip: String, port: UInt16) -> String { "http://\(ip):\(port)" }

    let model: HubViewModel
    let status: () -> BareumStatus
    var present: (NSAlert, @escaping (Bool) -> Void) -> Void
    var devicesSelected = false
    private var korean: Bool { AppLanguage.shared.resolvedCode == "ko" }
    private var active: [BareumSession] { model.bareumAccess?.gate.active() ?? [] }

    init(model: HubViewModel, status: @escaping () -> BareumStatus, window: @escaping () -> NSWindow?) {
        self.model = model
        self.status = status
        present = { alert, done in
            guard let parent = window(), parent.attachedSheet == nil else { done(false); return }
            alert.beginSheetModal(for: parent) { done($0 == .alertSecondButtonReturn) }
        }
    }

    func enabled(_ command: Command) -> Bool {
        let current = status()
        if command == .reset { return current.needsReview && current.server == .listening }
        guard current.phase == .running else { return false }
        switch command {
        case .require: return current.tailnetEnabled
        case .disconnect: return !active.isEmpty
        case .copyCode: return !model.directToken.isEmpty
        case .copyLink:
            guard !devicesSelected, model.screenRecording, model.accessibility else { return false }
            return model.shareTab == .direct ? model.directError == nil && model.directShareURL != nil
                : current.tailnetEnabled && model.networkError == nil && model.remoteURL != nil
        default: return true
        }
    }

    func perform(_ command: Command) {
        guard enabled(command) else { return }
        let current = status()
        let access = model.bareumAccess
        do {
            switch command {
            case .copyLink:
                if model.shareTab == .direct { model.copyDirectURL() } else { model.copyURL() }
            case .copyCode:
                BareumClipboard.copySecret(model.directToken)
            case .lan: model.setDirectEnabled(!model.directEnabled)
            case .tailnet: try access?.setTailnetEnabled(!current.tailnetEnabled)
            case .require:
                if !current.requireCode { try access?.setRequired(true); return }
                let address = model.remoteURL
                confirm(.open) { [weak self] in
                    guard let self, self.enabled(.require), let address, self.model.remoteURL == address,
                          self.model.networkError == nil else { throw BareumAccessError.noTailnet }
                    try access?.setRequired(false)
                }
            case .rotate:
                confirm(.rotate) { [weak self] in
                    guard let self, self.enabled(.rotate) else { return }
                    access?.rotate { [weak self] ok in if !ok { self?.failure(nil) } }
                }
            case .reset:
                confirm(.reset) { [weak self] in
                    guard let self, self.enabled(.reset) else { return }
                    Task { @MainActor in
                        do { try await access?.startWithNewSettings() } catch { self.failure(error) }
                    }
                }
            case .disconnect:
                for session in active { access?.gate.disconnect(session.id) }
                access?.refresh()
            }
        } catch { failure(error) }
    }

    private func confirm(_ kind: Confirmation, apply: @escaping () throws -> Void) {
        let alert = kind.alert(korean: korean, count: active.count, required: status().requireCode)
        present(alert) { [weak self] confirmed in
            guard confirmed else { return }
            do { try apply() } catch { self?.failure(error) }
        }
    }

    private func failure(_ error: Error?) {
        let alert = NSAlert()
        alert.messageText = korean ? "접속 설정을 바꾸지 못했습니다." : "Could not change access settings."
        if let error = error as? BareumAccessError { alert.informativeText = error.message(korean: korean) }
        present(alert) { _ in }
    }

    func accessMenu(settingsOnly: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let ko = korean
        func add(_ command: Command, _ title: String, checked: Bool = false) {
            let item = menu.addItem(withTitle: title, action: #selector(clicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.rawValue
            item.isEnabled = enabled(command)
            item.state = checked ? .on : .off
            if command == .copyLink {
                item.keyEquivalent = "c"
                item.keyEquivalentModifierMask = [.command, .shift]
            }
        }
        if !settingsOnly {
            add(.copyLink, ko ? "링크 복사" : "Copy Link")
            add(.copyCode, ko ? "접속 코드 복사" : "Copy Access Code")
            add(.rotate, ko ? "새 접속 코드 만들기…" : "New Access Code…")
            menu.addItem(.separator())
        }
        add(.tailnet, ko ? "Tailscale 접속 받기" : "Accept Tailscale Connections", checked: status().tailnetEnabled)
        add(.require, ko ? "Tailscale 접속에 코드 요구" : "Require Code over Tailscale", checked: status().requireCode)
        if !settingsOnly {
            add(.lan, ko ? "LAN / VPN 접속 받기" : "Accept LAN / VPN Connections", checked: model.directEnabled)
            menu.addItem(.separator())
            add(.disconnect, ko ? "모든 연결 끊기" : "Disconnect All", checked: false)
        }
        return menu
    }

    @objc private func clicked(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = Command(rawValue: raw) else { return }
        perform(command)
    }
}
