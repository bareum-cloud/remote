import AppKit
import CryptoKit
import UserNotifications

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
    private let key: Data
    private var require: Bool
    var refresh: () -> Void = {}

    init(host: HostController, gate: BareumGateState, url: URL = SettingsStore.defaultURL,
         monitor: BareumStatusMonitor? = nil) {
        self.host = host
        self.gate = gate
        self.url = url
        self.monitor = monitor ?? .shared
        let root = SettingsStore.readDictionary(from: url)
        require = JSONObject.bool(root, "bareumRequireCodeOnTailnet") ?? true
        if let raw = root["bareumCookieKey"] as? String, let data = Data(base64Encoded: raw), data.count == 32 {
            key = data
        } else {
            key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        }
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
            connected: { [weak self] in self?.connected($0) }
        ))
        host.bareumAccess = self
    }

    func bootstrap() async throws {
        guard let host else { throw PlatformError("Host unavailable.", status: 500) }
        _ = try await withCheckedThrowingContinuation { continuation in
            host.updateDirect(rotateToken: host.directConfig.token.isEmpty) { continuation.resume(with: $0) }
        } as DirectNetworkConfig
    }

    // 설정 대기열 안에서 저장과 메모리 교체 사이에는 다른 작업에 제어를 넘기지 않는다.
    func applyCode(_ next: DirectNetworkConfig, rotate: Bool, host: HostController,
                   listening: @escaping (Bool) -> Void, finish: @escaping () -> Void,
                   completion: @escaping @MainActor (Result<DirectNetworkConfig, Error>) -> Void) -> Bool {
        guard rotate || !gate.ready else { return false }
        do {
            try commit(next, on: host) { [self] error in
                listening(next.enabled && error == nil)
                host.directError = error == nil ? nil : "LAN listener unavailable."
                refresh()
                finish()
                completion(.success(next))
            }
        } catch {
            finish()
            completion(.failure(PlatformError("Could not save access settings.", status: 500)))
        }
        return true
    }

    private func commit(_ next: DirectNetworkConfig, on host: HostController,
                completion: @escaping @MainActor (Error?) -> Void) throws {
        try SettingsStore.update(at: url) { root in
            root["directNetwork"] = next.dictionary
            root["bareumCookieKey"] = key.base64EncodedString()
            root["bareumRequireCodeOnTailnet"] = require
        }
        host.directConfig = next
        gate.replace(code: next.token, key: key, require: require)
        monitor.setGate(gate)
        if let apply = host.onDirectConfigChanged { apply(next, completion) }
        else { completion(nil) }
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
        guard let host, gate.ready else { throw PlatformError("Host unavailable.", status: 500) }
        try SettingsStore.update(at: url) { $0["bareumRequireCodeOnTailnet"] = enabled }
        require = enabled
        gate.replace(code: host.directConfig.token, key: key, require: require)
        monitor.setGate(gate)
        refresh()
    }

    func title(_ session: BareumSession) -> String {
        guard session.lane == .tailnet, let node = host?.access?.peers.first(where: {
            $0.TailscaleIPs?.contains(session.ip) == true
        }) else { return session.ip }
        return PeerDiscovery.resolvePeerDisplayName(hostName: node.HostName ?? "", dnsName: node.DNSName)
    }

    private func connected(_ session: BareumSession) {
        refresh()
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
