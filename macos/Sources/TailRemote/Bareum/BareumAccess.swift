import AppKit
import CryptoKit
import UserNotifications

enum BareumAccessError: LocalizedError {
    case needsReview, stopped, noTailnet

    var errorDescription: String? { message(korean: false) }

    func message(korean: Bool) -> String {
        switch self {
        case .needsReview: return korean ? "창에서 새 설정으로 시작한 뒤 바꿀 수 있습니다." : "Start with new settings in the window first."
        case .stopped: return korean ? "로컬 서버가 멈췄습니다. 앱을 다시 켜세요." : "The local server stopped. Restart the app."
        case .noTailnet: return korean ? "Tailscale에 연결된 뒤에 끌 수 있습니다." : "Connect to Tailscale before turning this off."
        }
    }
}

@MainActor
final class BareumAccess {
    nonisolated static func newCode(replacing previous: String) -> String {
        var next: String
        repeat {
            let random = SymmetricKey(size: .bits128)
            let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)
            next = random.withUnsafeBytes { bytes in
                String(decoding: bytes.prefix(6).map { alphabet[Int($0 & 31)] }, as: UTF8.self)
            }
        } while DirectNetworkConfig.constantTimeEqual(previous, next)
        return next
    }

    private weak var host: HostController?
    let gate: BareumGateState
    let url: URL
    private let monitor: BareumStatusMonitor
    private var credentials: BareumCredentials
    private(set) var needsReview: Bool
    var refresh: () -> Void = {}
    var reconnect: () -> Void = {}
    // 종료할 때 게시를 지우는 함수다. 앱만 넣으므로 시험이 실제 Tailscale 을 바꾸지 않는다.
    var removeRoute: (@Sendable (ContinuousClock.Instant) -> BareumServeRoute.Removal)?
    var serveTurn = BareumServeTurn.shared
    private var listened = false

    init(host: HostController, gate: BareumGateState, url: URL = SettingsStore.defaultURL,
         monitor: BareumStatusMonitor? = nil) {
        self.host = host
        self.gate = gate
        self.url = url
        self.monitor = monitor ?? .shared
        let root = SettingsStore.readDictionary(from: url)
        credentials = BareumSettings.credentials(in: root)
        needsReview = BareumSettings.needsReview(root)
        gate.install(.init(
            viewing: { [weak host] in host?.media.hasViewer(address: $0) ?? false },
            end: { [weak host] in host?.media.endViewers(address: $0) },
            kick: { [weak host] in host?.media.bareumKick($0) },
            alive: { [weak host] in host?.media.sessionAccess(sessionID: $0, callerIP: nil, direct: false) != .notFound },
            audit: { [weak host, weak gate] in
                Task { @MainActor in
                    guard let host, let gate else { return }
                    let summaries = await host.media.sessionSummaries()
                    let ids = summaries.compactMap { $0["id"] as? String }.filter {
                        host.media.sessionAccess(sessionID: $0, callerIP: nil, direct: false) != .notFound
                    }
                    if gate.reconcile(ids) > 0 { NSLog("Bareum Remote: untracked remote session closed") }
                }
            },
            connected: { [weak self] in self?.connected($0) },
            sessionsChanged: { [weak self] in self?.refresh() }
        ))
        host.bareumAccess = self
    }

    // 관문이 준비되기 전에 「실행 중」으로 넘어가지 않는다. 게시는 그 상태를 보고 시작한다.
    func start(_ server: HostHTTPServer) async throws -> Bool {
        try await server.waitUntilListening()
        listened = true
        guard monitor.current.server == .starting else { return false }
        try await bootstrap()
        guard !gate.closed else { return false }
        monitor.setServer(.listening)
        return true
    }

    var mayPublish: Bool { gate.ready && monitor.current.server == .listening }
    // 설정을 읽지 못한 동안에도 앞 실행이 남긴 게시는 확인해서 지운다.
    var maySync: Bool { mayPublish || (needsReview && !gate.closed && monitor.current.server == .listening) }

    // 우리 포트를 열었던 앱만 게시를 지운다. 둘째로 켜져 포트를 열지 못한 앱은 첫 앱의 게시를 건드리지 않는다.
    @discardableResult
    func quit() -> BareumServeRoute.Removal? {
        guard listened, let removeRoute else { return nil }
        gate.close()
        let result = BareumQuit.withdraw(turn: serveTurn, lock: BareumQuit.lockURL(beside: url), remove: removeRoute)
        if !result.isGone { NSLog("Bareum Remote: the Serve route was not confirmed as removed") }
        return result
    }

    func bootstrap() async throws {
        guard let host else { throw PlatformError("Host unavailable.", status: 500) }
        guard !needsReview else {
            monitor.setGate(gate, needsReview: true)
            return
        }
        _ = try await withCheckedThrowingContinuation { continuation in
            host.updateDirect(rotateToken: host.directConfig.token.isEmpty) { continuation.resume(with: $0) }
        } as DirectNetworkConfig
    }

    func startWithNewSettings() async throws {
        guard needsReview, let host else { return }
        let lan = DirectNetworkConfig(enabled: false, token: Self.newCode(replacing: host.directConfig.token))
        let next = BareumCredentials.fresh(after: credentials.generation).replacing(code: lan.token)
        try save(next, lan: lan, reset: true)
        refresh()
        reconnect()
    }

    // 설정 대기열 안에서 저장과 메모리 교체 사이에는 다른 작업에 제어를 넘기지 않는다.
    func applyCode(_ next: DirectNetworkConfig, rotate: Bool, host: HostController,
                   listening: @escaping (Bool) -> Void, finish: @escaping () -> Void,
                   completion: @escaping @MainActor (Result<DirectNetworkConfig, Error>) -> Void) -> Bool {
        guard rotate || !gate.ready else { return false }
        do {
            guard !needsReview else { throw BareumAccessError.needsReview }
            try save(credentials.replacing(code: next.token), lan: next)
            let done: @MainActor (Error?) -> Void = { error in
                listening(next.enabled && error == nil)
                host.recordDirectError(error.map { _ in PlatformError("LAN listener unavailable.") })
                finish()
                completion(.success(next))
            }
            if let apply = host.onDirectConfigChanged { apply(next, done) } else { done(nil) }
        } catch {
            finish()
            completion(.failure(error is BareumAccessError ? error
                                : PlatformError("Could not save access settings.", status: 500)))
        }
        return true
    }

    private func save(_ next: BareumCredentials, lan: DirectNetworkConfig? = nil, reset: Bool = false) throws {
        guard let host else { throw PlatformError("Host unavailable.", status: 500) }
        guard !gate.closed else { throw BareumAccessError.stopped }
        let lan = lan ?? host.directConfig
        try SettingsStore.update(at: url, reset: reset) { BareumSettings.write(next, lan: lan, to: &$0) }
        if reset { needsReview = false }
        host.directConfig = lan
        use(next)
    }

    private func use(_ next: BareumCredentials) {
        credentials = next
        gate.replace(next)
        monitor.setGate(gate, needsReview: needsReview)
    }

    func rotate(completion: @escaping (Bool) -> Void) {
        host?.updateDirect(rotateToken: true) { result in
            switch result {
            case .success: completion(true)
            case .failure: completion(false)
            }
        }
    }

    func setRequired(_ enabled: Bool) throws {
        guard gate.ready else { throw PlatformError("Host unavailable.", status: 500) }
        guard enabled || credentials.tailnetEnabled else { throw BareumAccessError.noTailnet }
        guard let next = enabled ? credentials.requiringCode() : credentials.openingConnectedTailnet() else {
            throw BareumAccessError.noTailnet
        }
        try save(next)
        refresh()
    }

    func setTailnetEnabled(_ enabled: Bool) throws {
        guard gate.ready else { throw PlatformError("Host unavailable.", status: 500) }
        // 접속을 끄거나 예전 설정에서 다시 켤 때 코드 면제와 이전 연결을 함께 버린다.
        var next = enabled && credentials.tailnetEnabled ? credentials : credentials.requiringCode().connected(to: nil)
        next.tailnetEnabled = enabled
        try save(next)
        refresh()
        reconnect()
    }

    // 새 테일넷의 요청을 받기 전에 부른다. 저장하지 못해도 메모리의 요구는 먼저 켠다.
    func tailnetConnected(_ remote: URL) {
        let labels = (remote.host ?? "").lowercased().split(separator: ".")
        let next = credentials.connected(to: labels.count > 2 ? labels.dropFirst().joined(separator: ".") : nil)
        let changed = next.generation != credentials.generation
        use(next)
        guard changed else { return }
        do { try save(next) } catch { NSLog("Bareum Remote: could not save the access code requirement") }
        refresh()
    }

    // 테일넷을 껐거나 설정을 읽지 못했으면 게시를 지우고 성공 여부를 돌려준다. 켜져 있으면 nil 이다.
    func withdrawIfTailnetOff(_ server: HostHTTPServer,
                              remove: @escaping @Sendable () -> BareumServeRoute.Removal = { BareumServeRoute.remove() }) async -> Bool? {
        guard let host, needsReview || !credentials.tailnetEnabled else { return nil }
        await server.setRemoteURL(nil)
        host.access = nil
        let result = await Task.detached(priority: .utility) { remove() }.value
        host.networkError = result == .failed ? result.message(korean: AppLanguage.shared.resolvedCode == "ko") : nil
        return result.isGone
    }

    func disconnect(_ id: String) {
        gate.disconnect(id)
    }

    func title(_ session: BareumSession) -> String {
        guard session.lane == .tailnet, let node = host?.access?.peers.first(where: {
            $0.TailscaleIPs?.contains(session.ip) == true
        }) else { return session.ip }
        return PeerDiscovery.resolvePeerDisplayName(hostName: node.HostName ?? "", dnsName: node.DNSName)
    }

    private func connected(_ session: BareumSession) {
        guard Bundle.main.bundleIdentifier == BareumIdentity.bundleIdentifier else { return }
        let content = UNMutableNotificationContent()
        content.title = AppLanguage.shared.resolvedCode == "ko" ? "원격 기기가 연결되었습니다" : "Remote device connected"
        content.body = title(session)
        Task { @MainActor in
            do {
                let center = UNUserNotificationCenter.current()
                guard try await center.requestAuthorization(options: [.alert]) else { return }
                try await center.add(UNNotificationRequest(identifier: session.id, content: content, trigger: nil))
            } catch { NSLog("Bareum Remote: connection notification unavailable") }
        }
    }
}
