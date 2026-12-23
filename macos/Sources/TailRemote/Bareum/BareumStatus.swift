import AppKit

struct BareumStatus: Codable, Equatable {
    enum Surface: String, CaseIterable {
        case banner, windowBadge, lanCard, tailscaleCard, devices
        case menuTitle, menuList, menuTooltip
        case start, status, url, directOn, alert, help

        var isCompact: Bool { self == .windowBadge || self == .menuTitle }
    }

    enum Server: String, Codable {
        case stopped, starting, listening, failed, unreachable
    }

    var server: Server = .stopped
    var startupError: String?
    var remoteBlocked = BareumGateState().blocksRemote
    var original = BareumOriginalPresence()
    var checkedAt: Date?
    var loginAllowed = BareumGateState.allowsPublication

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
        let blocked = korean ? "원격 차단" : "Remote blocked"
        let error = startupError.map { (korean ? "서버 오류: " : "Server error: ") + $0 }
        if surface.isCompact {
            let shortBlock = korean ? "차단" : "Blocked"
            let shortError = korean ? "오류" : "Err"
            let words = [error == nil ? nil : shortError, remoteBlocked ? shortBlock : nil].compactMap { $0 }
            return words.isEmpty ? nil : words.joined(separator: " · ")
        }
        guard remoteBlocked || error != nil else { return nil }
        var text = [error, remoteBlocked ? blocked : nil].compactMap { $0 }.joined(separator: "\n")
        guard remoteBlocked else { return text }
        if [.banner, .menuList, .menuTooltip].contains(surface), error == nil {
            if server == .listening { text += korean ? "\n로컬 서버 실행 중" : "\nLocal server listening" }
            if server == .starting { text += korean ? "\n로컬 서버 시작 중" : "\nLocal server starting" }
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

    var serverDescription: String {
        switch server {
        case .stopped: return "Host process is stopped."
        case .starting: return "Local server is starting."
        case .listening: return "Local server is listening."
        case .failed: return "Local server stopped with an error."
        case .unreachable: return "Could not read status from the running host."
        }
    }

    func directResultText(enabled: Bool) -> String? {
        guard remoteBlocked else { return nil }
        return "Remote blocked · LAN setting is " + (enabled ? "on." : "off.")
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

    func setServer(_ server: BareumStatus.Server, error: String? = nil) {
        var status = current
        status.server = server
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
