import AppKit

struct BareumStatus: Codable, Equatable {
    enum Surface: String, CaseIterable {
        case banner, windowBadge, lanCard, tailscaleCard, devices
        case menuTitle, menuList, menuTooltip
        case alert
    }

    enum Server: String, Codable {
        case stopped, starting, listening, failed, unreachable
    }

    var server: Server = .stopped
    var startupError: String?
    var remoteBlocked = true
    var original = BareumOriginalPresence()
    var checkedAt: Date?
    var loginAllowed = true
    var requireCode = true
    var needsReview = false
    var tailnetEnabled = true

    // 표시용 이력은 로컬 상태 응답의 형식에 넣지 않는다.
    var hasListened = false
    enum CodingKeys: String, CodingKey {
        case server, startupError, remoteBlocked, original, checkedAt, loginAllowed, requireCode, needsReview, tailnetEnabled
    }

    enum Phase { case starting, blocked, running }
    var phase: Phase {
        if needsReview || startupError != nil || server == .failed || server == .unreachable { return .blocked }
        if server == .starting || (server == .stopped && !hasListened) { return .starting }
        return server == .listening && !remoteBlocked ? .running : .blocked
    }

    @MainActor
    static func read() async -> Self {
        var original = await Task.detached(priority: .utility) {
            BareumOriginalPresence.read(app: .unknown)
        }.value
        original.app = BareumOriginalPresence.appState()
        return Self(original: original, checkedAt: Date())
    }

    @MainActor
    static func readLocally() -> Self {
        Self(original: .read(app: BareumOriginalPresence.appState()), checkedAt: Date())
    }

    func blockedText(_ surface: Surface, korean: Bool, lanConfigured: Bool = false) -> String? {
        switch surface {
        case .banner, .windowBadge, .menuList, .menuTooltip: return nil
        case .menuTitle:
            if phase == .blocked { return korean ? "차단" : "Blocked" }
            if tailnetEnabled && !requireCode { return korean ? "코드 없음" : "No code" }
            return nil
        case .alert, .lanCard, .tailscaleCard, .devices: break
        }
        if phase == .starting { return korean ? "시작하는 중…" : "Starting…" }
        let presence = surface == .alert ? original.message(korean: korean) : nil
        guard phase == .blocked else { return presence }
        let reason = blockReason(korean: korean)
        let lan = surface == .lanCard && lanConfigured ? (korean ? "LAN 설정: 켜짐" : "LAN setting: on") : nil
        return [reason, lan, presence].compactMap { $0 }.joined(separator: "\n")
    }

    func blockReason(korean: Bool) -> String {
        needsReview ? (korean ? "설정 파일을 읽지 못함" : "Settings file unreadable")
            : (korean ? "서버를 시작하지 못했습니다. 앱을 다시 켜세요" : "The server could not start. Restart the app")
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
    private let idleInterval: Duration
    private let visibleInterval: Duration
    private var workspaceObservers: [NSObjectProtocol] = []
    private var scheduled: Task<Void, Never>?
    private var isReading = false
    private var refreshPending = false
    private var windowVisible = false
    private var onChange: ((BareumStatus) -> Void)?
    private(set) var current = BareumStatus()

    init(idleInterval: Duration = .seconds(30), visibleInterval: Duration = .seconds(4),
         read: @escaping @MainActor () async -> BareumStatus = { await BareumStatus.read() }) {
        self.idleInterval = idleInterval
        self.visibleInterval = visibleInterval
        self.read = read
    }

    func start(onChange: @escaping (BareumStatus) -> Void) {
        guard self.onChange == nil else { return }
        self.onChange = onChange
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map { name in
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    guard app?.bundleIdentifier == BareumOriginalPresence.bundleIdentifier, let self else { return }
                    var status = self.current
                    status.original.app = BareumOriginalPresence.appState()
                    self.publish(status)
                    self.refresh()
                }
            }
        }
        refresh()
    }

    func setWindowVisible(_ visible: Bool) {
        guard windowVisible != visible else { return }
        windowVisible = visible
        if visible {
            refresh()
        } else if !isReading {
            scheduleCheck(after: idleInterval)
        }
    }

    func refresh() {
        guard onChange != nil else { return }
        if isReading {
            refreshPending = true
        } else {
            scheduleCheck(after: .zero)
        }
    }

    func setGate(_ gate: BareumGateState, needsReview: Bool = false) {
        var status = current
        status.remoteBlocked = !gate.ready
        status.requireCode = gate.required
        status.needsReview = needsReview
        status.tailnetEnabled = gate.credentials.tailnetEnabled
        publish(status)
    }

    func setServer(_ server: BareumStatus.Server, error: String? = nil) {
        var status = current
        status.server = server
        if server == .listening { status.hasListened = true }
        if server != .listening { status.remoteBlocked = true }
        status.startupError = error
        publish(status)
    }

    private func scheduleCheck(after delay: Duration) {
        scheduled?.cancel()
        guard onChange != nil else { return }
        scheduled = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            self.scheduled = nil
            await self.check()
        }
    }

    private func check() async {
        isReading = true
        let reading = await read()
        isReading = false
        guard onChange != nil else { return }
        var status = current
        status.original = reading.original
        status.checkedAt = reading.checkedAt
        publish(status)
        let interval = windowVisible ? visibleInterval : idleInterval
        let delay: Duration = refreshPending ? .zero : interval
        refreshPending = false
        scheduleCheck(after: delay)
    }

    private func publish(_ status: BareumStatus) {
        guard status != current else { return }
        if status.remoteBlocked != current.remoteBlocked || status.tailnetEnabled != current.tailnetEnabled {
            PeerDiscovery.bareumInvalidate()
        }
        current = status
        onChange?(status)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    func stop() {
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        onChange = nil
        refreshPending = false
        scheduled?.cancel()
        scheduled = nil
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

extension BareumStatus {
    func tailnetNotice(error: String?, korean: Bool) -> String? {
        if remoteBlocked { return blockedText(.tailscaleCard, korean: korean) }
        if !tailnetEnabled {
            let off = korean ? "Tailscale 접속을 껐습니다." : "Tailscale access is off."
            return [off, error].compactMap { $0 }.joined(separator: "\n")
        }
        guard error != nil, error != TSAccess.AccessError.tunRequired.errorDescription, !TSAccess.isInstalled() else { return nil }
        return korean ? "Tailscale이 없어 LAN / VPN 방식만 씁니다." : "Tailscale is not installed. Use LAN / VPN."
    }
}
