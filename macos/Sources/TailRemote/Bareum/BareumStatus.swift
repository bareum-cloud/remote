import AppKit

struct BareumStatus: Codable, Equatable {
    enum Surface: String, CaseIterable {
        case banner, windowBadge, lanCard, tailscaleCard, devices
        case menuTitle, menuList, menuTooltip
        case start, status, url, directOn, alert, help

        var isCompact: Bool { self == .windowBadge || self == .menuTitle }
    }

    var remoteBlocked = BareumGateState().blocksRemote
    var original = BareumOriginalPresence()
    var checkedAt: Date?
    var loginAllowed = BareumGateState.allowsPublication

    @MainActor
    static func read() async -> Self {
        let app = BareumOriginalPresence.appState()
        return await Task.detached(priority: .utility) {
            Self(original: .read(app: app), checkedAt: Date())
        }.value
    }

    @MainActor
    static func readForCommand(running: Bool, request: () -> Data?, read: (() -> Self)? = nil) -> Self {
        guard running else { return read?() ?? readLocally() }
        guard let data = request(), let status = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self(original: .init(serveFailure: .hostQueryFailed), checkedAt: Date())
        }
        return status
    }

    @MainActor
    static func readLocally() -> Self {
        Self(original: .read(app: BareumOriginalPresence.appState()), checkedAt: Date())
    }

    func blockedText(_ surface: Surface, korean: Bool, lanConfigured: Bool = false) -> String? {
        guard remoteBlocked else { return nil }
        var text = korean ? "원격 차단" : "Remote blocked"
        if surface.isCompact {
            if original.hasPresence { text += korean ? " · 원본 실행" : " · Original running" }
            if original.hasUnknown { text += korean ? " · 확인하지 못함" : " · Could not verify" }
            return text
        }
        if surface == .lanCard && lanConfigured {
            text += korean ? " · LAN 설정 켜짐" : " · LAN setting is on"
        }
        let reading = original.message(korean: korean)
            ?? (korean ? "원본 앱, 데몬 소켓 및 Serve 항목이 감지되지 않았습니다."
                       : "No original app, daemon socket, or Serve route detected.")
        text += "\n" + reading
        if let checkedAt {
            text += "\n" + (korean ? "확인 시각 " : "Checked ") + Self.kst(checkedAt)
        }
        return text
    }

    private static func kst(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyy-MM-dd HH:mm 'KST'"
        return formatter.string(from: date)
    }

    func loginDisabledText(korean: Bool) -> String? {
        guard !loginAllowed else { return nil }
        return korean ? "이 버전의 Bareum Remote가 로그인 시 실행을 막습니다."
                      : "This build of Bareum Remote disables launch at login."
    }

    func updatesDisabledText(korean: Bool, configured: Bool = BareumIdentity.updateManifestURL != nil) -> String? {
        guard !configured else { return nil }
        return korean ? "업데이트 꺼짐 · 이 버전에는 업데이트 URL이 없습니다."
                      : "Updates off · This build has no update URL."
    }

    func alertText(_ summary: String, korean: Bool) -> String {
        [summary, blockedText(.alert, korean: korean)].compactMap { $0 }.joined(separator: "\n\n")
    }
}

@MainActor
final class BareumStatusMonitor {
    static let shared = BareumStatusMonitor()
    static let didChange = Notification.Name("BareumStatusDidChange")

    private let read: @MainActor () async -> BareumStatus
    private var task: Task<Void, Never>?
    private(set) var current = BareumStatus()

    init(read: @escaping @MainActor () async -> BareumStatus = { await BareumStatus.read() }) {
        self.read = read
    }

    func start(interval: Duration = .seconds(4), onChange: @escaping (BareumStatus) -> Void) {
        guard task == nil else { return }
        task = Task { [weak self, read] in
            while !Task.isCancelled {
                let status = await read()
                guard let self, !Task.isCancelled else { return }
                self.current = status
                onChange(self.current)
                NotificationCenter.default.post(name: Self.didChange, object: self)
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

extension BareumStatusMonitor {
    func response(to request: HostRequest) throws -> HostResponse? {
        guard request.method == "GET", request.path == BareumStatus.path else { return nil }
        guard request.local else { return .error("Local access required.", status: 403) }
        return HostResponse(status: 200, type: "application/json", body: try JSONEncoder().encode(current))
    }
}

extension BareumStatus {
    static let path = "/api/bareum-status"
}
