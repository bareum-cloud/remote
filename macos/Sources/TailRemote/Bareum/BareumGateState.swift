import CryptoKit
import Foundation
import os

enum BareumLane: String {
    case lan, tailnet
    var cookie: String { self == .lan ? BareumIdentity.lanCookieName : BareumIdentity.tailnetCookieName }

    func header(_ value: String) -> String {
        "\(cookie)=\(value); HttpOnly; SameSite=Lax; Path=/; Max-Age=2592000" + (self == .tailnet ? "; Secure" : "")
    }

    func digest(_ credentials: BareumCredentials) -> String {
        let text = "v2|\(rawValue)|\(credentials.generation)|\(credentials.code)"
        return HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: credentials.key))
            .map { String(format: "%02x", $0) }.joined()
    }
}

// 세대 번호는 이 형식의 함수에서만 오른다. 파일, 쿠키 계산, 들어온 요청의 확인이 같은 번호를 쓴다.
struct BareumCredentials: Sendable {
    private(set) var code = ""
    private(set) var key = Data()
    private(set) var generation = 0
    private(set) var openTailnet: String?
    private(set) var connectedTailnet: String?
    var tailnetEnabled = true

    init() {}

    init(code: String, key: Data, generation: Int, openTailnet: String?, tailnetEnabled: Bool) {
        self.code = code
        self.key = key
        self.generation = generation
        self.openTailnet = openTailnet
        self.tailnetEnabled = tailnetEnabled
    }

    static func fresh(after generation: Int = 0) -> Self {
        Self(code: "", key: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) },
             generation: generation &+ 1, openTailnet: nil, tailnetEnabled: true)
    }

    // 코드 없이 열어 둔 테일넷에 지금 연결된 것이 확인됐을 때만 요구를 끈다.
    var requiresCode: Bool { openTailnet == nil || openTailnet != connectedTailnet }

    func replacing(code next: String) -> Self {
        guard !DirectNetworkConfig.constantTimeEqual(code, next) else { return self }
        var copy = self
        copy.code = next
        copy.generation &+= 1
        return copy
    }

    func requiringCode() -> Self {
        guard openTailnet != nil else { return self }
        var copy = self
        copy.openTailnet = nil
        copy.generation &+= 1
        return copy
    }

    func openingConnectedTailnet() -> Self? {
        guard let connectedTailnet else { return nil }
        var copy = self
        copy.openTailnet = connectedTailnet
        return copy
    }

    func connected(to tailnet: String?) -> Self {
        var copy = self
        copy.connectedTailnet = tailnet
        return openTailnet == tailnet ? copy : copy.requiringCode()
    }
}

struct BareumSession: Sendable {
    let id: String
    let lane: BareumLane
    let ip: String
    let started = Date()
}

struct BareumLogin {
    // 링크는 다른 웹 페이지도 부를 수 있다. 출처를 확인한 입력 칸과 나눠 센다.
    enum Source { case form, link, otherSite }
    let code: String
    let source: Source
}

// 관문을 지난 요청의 확인을 처리기와 본문 읽기까지 전달한다. 로컬 요청에는 값이 없다.
enum BareumAdmission {
    /// 함수를 그대로 TaskLocal 에 두면 Swift 6.3(Xcode 26)이 배포 빌드에서 그 타입의 정보를 만들다 죽는다. 그래서 구조체로 감싼다.
    struct Check: Sendable {
        let run: @Sendable () -> Bool
        func callAsFunction() -> Bool { run() }
    }
    @TaskLocal static var isCurrent: Check?

    @TaskLocal static var pasteInputs: [PlatformInputSession] = []

    static var inputCurrent: Bool { isCurrent?() != false && !pasteInputs.contains { $0.stopped } }
    static var inputAllowed: Bool { !Task.isCancelled && inputCurrent }

    static func check() throws {
        guard isCurrent?() != false else {
            throw PlatformError("Access settings changed. Sign in again.", status: 401)
        }
    }
}

final class BareumGateState: @unchecked Sendable {
    static let allowsBonjour = false
    static let failureLimit = 5
    static let linkFailureLimit = 3
    static let trackedPeers = 256
    static let failureWindow: TimeInterval = 60

    #if !TAILREMOTE_RELEASE_APP
    var upstreamBehaviorForTesting: Bool {
        get { state.withLock { $0.upstream } }
        set { state.withLock { $0.upstream = newValue } }
    }
    var upstreamCookieNameForTesting: String? {
        get { state.withLock { $0.name } }
        set { state.withLock { $0.name = newValue } }
    }
    #endif
    var upstream: Bool {
        #if !TAILREMOTE_RELEASE_APP
        return upstreamBehaviorForTesting
        #else
        return false
        #endif
    }
    var lanCookieName: String {
        #if !TAILREMOTE_RELEASE_APP
        if let upstreamCookieNameForTesting { return upstreamCookieNameForTesting }
        #endif
        return BareumIdentity.lanCookieName
    }

    struct Hooks: Sendable {
        var viewing: @MainActor @Sendable (String) -> Bool = { _ in false }
        var end: @MainActor @Sendable (String) -> Void = { _ in }
        var kick: @MainActor @Sendable (String) -> Void = { _ in }
        var alive: @MainActor @Sendable (String) -> Bool = { _ in true }
        var audit: @MainActor @Sendable () -> Void = {}
        var connected: @MainActor @Sendable (BareumSession) -> Void = { _ in }
        var sessionsChanged: @MainActor @Sendable () -> Void = {}
    }
    private struct Failure {
        let time: TimeInterval
        let link: Bool
    }
    private struct State {
        #if !TAILREMOTE_RELEASE_APP
        var upstream = false
        var name: String?
        #endif
        var hooks: Hooks?
        var credentials = BareumCredentials()
        var closed = false
        var pending = 0
        var auditDue = false
        var sessions: [String: BareumSession] = [:]
        var failures: [String: [Failure]] = [:]
        var ready: Bool { hooks != nil && !closed && !credentials.code.isEmpty && credentials.key.count == 32 }

        func accepts(_ admission: Admission) -> Bool {
            ready && credentials.generation == admission.generation &&
                (admission.lane == .lan || credentials.tailnetEnabled)
        }

        mutating func takeSessions(where matches: (BareumSession) -> Bool) -> [String] {
            let ids = sessions.values.filter(matches).map(\.id)
            for id in ids { sessions[id] = nil }
            return ids
        }
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var ready: Bool { state.withLock { $0.ready } }
    var closed: Bool { state.withLock { $0.closed } }
    var installed: Bool { state.withLock { $0.hooks != nil } }
    var credentials: BareumCredentials { state.withLock { $0.credentials } }
    var required: Bool { state.withLock { $0.credentials.requiresCode || !$0.credentials.tailnetEnabled } }
    var sessions: [BareumSession] { state.withLock { Array($0.sessions.values) } }

    func install(_ hooks: Hooks) { state.withLock { $0.hooks = hooks } }

    @MainActor
    func replace(_ next: BareumCredentials) {
        revoke { s in
            let renewed = s.credentials.generation != next.generation || s.credentials.key != next.key
            if renewed {
                s.auditDue = s.ready
                s.failures.removeAll()
            }
            s.credentials = next
            return s.takeSessions { renewed || ($0.lane == .tailnet && !next.tailnetEnabled) }
        }
    }

    // 로컬 서버가 끝나면 다시 열지 않는다. 앱을 다시 켜야 한다.
    @MainActor
    func close() {
        revoke { s in
            s.auditDue = s.ready
            s.closed = true
            return s.takeSessions { _ in true }
        }
    }

    @MainActor
    private func revoke(_ change: (inout State) -> [String]) {
        let (hooks, ids) = state.withLockUnchecked { s in
            let ids = change(&s)
            return (s.hooks, ids)
        }
        for id in ids { hooks?.kick(id) }
        if !ids.isEmpty { hooks?.sessionsChanged() }
        auditIfIdle()
    }

    // 협상 중에는 미등록이 정상이다. 마지막 협상의 결과를 처리하고 남은 세션을 대조한다.
    func beginOffer() { state.withLock { $0.pending += 1 } }

    @MainActor
    func finishOffer() {
        state.withLock { $0.pending -= 1 }
        auditIfIdle()
    }

    @MainActor
    private func auditIfIdle() {
        let hooks = state.withLock { s -> Hooks? in
            guard s.auditDue && s.pending == 0 else { return nil }
            s.auditDue = false
            return s.hooks
        }
        hooks?.audit()
    }

    @MainActor
    func reconcile(_ ids: [String]) -> Int {
        let (hooks, missing) = state.withLock { s -> (Hooks?, [String]) in
            guard s.pending == 0 else { s.auditDue = true; return (nil, []) }
            return (s.hooks, ids.filter { s.sessions[$0] == nil })
        }
        for id in missing { hooks?.kick(id) }
        return missing.count
    }

    @MainActor
    func disconnect(_ id: String) {
        let hooks = state.withLock { s in s.sessions.removeValue(forKey: id) == nil ? nil : s.hooks }
        hooks?.kick(id)
        hooks?.sessionsChanged()
    }

    @MainActor
    func mediaSessionsChanged() {
        guard let hooks = state.withLock({ $0.hooks }) else { return }
        let ended = sessions.filter { !hooks.alive($0.id) }
        guard !ended.isEmpty else { return }
        state.withLock { s in
            for session in ended { s.sessions[session.id] = nil }
        }
        hooks.sessionsChanged()
    }

    @MainActor
    func active() -> [BareumSession] {
        guard let hooks = state.withLock({ $0.hooks }) else { return [] }
        return sessions.filter { hooks.alive($0.id) }.sorted { $0.started < $1.started }
    }

    struct Admission: Sendable {
        let generation: Int
        let lane: BareumLane
        let authenticated: Bool
        let header: String?
        let hooks: Hooks
    }
    enum Result {
        case allowed(Admission), unavailable, rejected, otherSite, limited(Int)
    }

    func isCurrent(_ admission: Admission) -> Bool { state.withLock { $0.accepts(admission) } }

    // 맞는 쿠키를 가장 먼저 본다. 틀린 횟수에는 로그인 시도만 들어가고, 거절은 쿠키를 지우지 않는다.
    // 쿠키는 256비트라 횟수를 세지 않아도 맞힐 수 없다.
    func check(lane: BareumLane, ip: String, login: BareumLogin?, cookies: [String],
               now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Result {
        state.withLock { s in
            guard s.ready, let hooks = s.hooks, lane == .lan || s.credentials.tailnetEnabled else { return .unavailable }
            func allow(_ authenticated: Bool, _ header: String? = nil) -> Result {
                .allowed(Admission(generation: s.credentials.generation, lane: lane,
                                   authenticated: authenticated, header: header, hooks: hooks))
            }
            let digest = lane.digest(s.credentials)
            if cookies.contains(where: { DirectNetworkConfig.constantTimeEqual($0, digest) }) {
                return allow(true, login == nil ? nil : lane.header(digest))
            }
            if lane == .tailnet && !s.credentials.requiresCode { return allow(true) }
            guard let login else { return allow(false) }
            guard login.source != .otherSite else { return .otherSite }

            var peer = lane.rawValue + "|" + ip
            if s.failures[peer] == nil && s.failures.count >= Self.trackedPeers {
                s.failures = s.failures.filter { now - ($0.value.last?.time ?? 0) < Self.failureWindow }
                // 자리가 없으면 새 주소들이 한 자리를 함께 쓴다. 세지 않고 비교하는 길을 남기지 않는다.
                if s.failures.count >= Self.trackedPeers { peer = "shared" }
            }
            var history = (s.failures[peer] ?? []).filter { now - $0.time < Self.failureWindow }
            let links = history.filter(\.link)
            let oldest = history.count >= Self.failureLimit ? history.first
                : (login.source == .link && links.count >= Self.linkFailureLimit ? links.first : nil)
            if let oldest { return .limited(max(1, Int(ceil(Self.failureWindow - (now - oldest.time))))) }
            if DirectNetworkConfig.tokenMatches(login.code, expected: s.credentials.code) {
                s.failures[peer] = nil
                return allow(true, lane.header(digest))
            }
            history.append(Failure(time: now, link: login.source == .link))
            s.failures[peer] = history
            return .rejected
        }
    }

    @MainActor
    func complete(_ admission: Admission, session: BareumSession?) -> Bool {
        let current = state.withLock { s in
            guard s.accepts(admission) else { return false }
            if let session { s.sessions[session.id] = session }
            return true
        }
        if let session {
            if current {
                if admission.hooks.alive(session.id) {
                    admission.hooks.sessionsChanged()
                    admission.hooks.connected(session)
                } else {
                    mediaSessionsChanged()
                }
            } else { admission.hooks.kick(session.id) }
        }
        return current
    }
}
