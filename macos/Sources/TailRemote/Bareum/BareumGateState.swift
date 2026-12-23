import CryptoKit
import Foundation
import os

enum BareumLane: String {
    case lan, tailnet
    var cookie: String { self == .lan ? BareumIdentity.lanCookieName : BareumIdentity.tailnetCookieName }

    func header(_ value: String) -> String {
        "\(cookie)=\(value); HttpOnly; SameSite=Lax; Path=/; Max-Age=\(value.isEmpty ? 0 : 2592000)" +
            (self == .tailnet ? "; Secure" : "")
    }

    func digest(key: Data, code: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data("v1|\(rawValue)|\(code)".utf8), using: SymmetricKey(data: key))
            .map { String(format: "%02x", $0) }.joined()
    }
}

struct BareumSession: Sendable {
    let id: String
    let lane: BareumLane
    let ip: String
    let started = Date()
}

final class BareumGateState: @unchecked Sendable {
    static let allowsBonjour = false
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
    }
    private struct State {
        #if !TAILREMOTE_RELEASE_APP
        var upstream = false
        var name: String?
        #endif
        var hooks: Hooks?
        var key = Data()
        var code = ""
        var require = true
        var pending = 0
        var auditDue = false
        var epoch: UInt64 = 0
        var sessions: [String: BareumSession] = [:]
        var failures: [String: [TimeInterval]] = [:]
        var ready: Bool { hooks != nil && !code.isEmpty && key.count == 32 }
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var ready: Bool { state.withLock { $0.ready } }
    var installed: Bool { state.withLock { $0.hooks != nil } }
    var required: Bool { state.withLock { $0.require } }
    var sessions: [BareumSession] { state.withLock { Array($0.sessions.values) } }

    func install(_ hooks: Hooks) { state.withLock { $0.hooks = hooks } }

    @MainActor
    func replace(code: String, key: Data, require: Bool) {
        let (hooks, ids) = state.withLock { s -> (Hooks?, [String]) in
            let revoke = !DirectNetworkConfig.constantTimeEqual(code, s.code) ||
                !DirectNetworkConfig.constantTimeEqual(s.key.base64EncodedString(), key.base64EncodedString()) || (require && !s.require)
            s.code = code
            s.key = key
            s.require = require
            guard revoke else { return (nil, []) }
            s.auditDue = s.ready
            s.epoch &+= 1
            s.failures.removeAll()
            let ids = Array(s.sessions.keys)
            s.sessions.removeAll()
            return (s.hooks, ids)
        }
        for id in ids { hooks?.kick(id) }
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
    }

    @MainActor
    func active() -> [BareumSession] {
        guard let hooks = state.withLock({ $0.hooks }) else { return [] }
        for session in sessions where !hooks.alive(session.id) {
            state.withLock { s in s.sessions[session.id] = nil }
        }
        return sessions.sorted { $0.started < $1.started }
    }

    struct Admission {
        let epoch: UInt64
        let authenticated: Bool
        let header: String?
        let hooks: Hooks
    }
    enum Result {
        case allowed(Admission), unavailable, rejected, limited(Int, String?)
    }

    func check(lane: BareumLane, ip: String, login: String?, cookie: String?,
               now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Result {
        state.withLock { s in
            guard s.ready, let hooks = s.hooks else { return .unavailable }
            func allow(_ authenticated: Bool, _ header: String? = nil) -> Result {
                .allowed(Admission(epoch: s.epoch, authenticated: authenticated, header: header, hooks: hooks))
            }
            if lane == .tailnet && !s.require { return allow(true) }
            guard login != nil || cookie != nil else { return allow(false) }
            let peer = lane.rawValue + "|" + ip
            var history = (s.failures[peer] ?? []).filter { now - $0 < 60 }
            let stale = cookie == nil ? nil : lane.header("")
            if history.count >= 5 { return .limited(max(1, Int(ceil(60 - (now - history[0])))), stale) }
            let digest = lane.digest(key: s.key, code: s.code)
            if let login {
                if DirectNetworkConfig.tokenMatches(login, expected: s.code) {
                    s.failures[peer] = nil
                    return allow(true, lane.header(digest))
                }
            } else if DirectNetworkConfig.constantTimeEqual(cookie ?? "", digest) {
                return allow(true)
            }
            if s.failures.count >= 256 && history.isEmpty {
                s.failures = s.failures.filter { now - ($0.value.last ?? 0) < 60 }
                if s.failures.count >= 256 { return .limited(60, stale) }
            }
            history.append(now)
            s.failures[peer] = history
            return login == nil ? allow(false, stale) : .rejected
        }
    }

    @MainActor
    func complete(_ admission: Admission, session: BareumSession?) -> Bool {
        let current = state.withLock { s in
            guard s.epoch == admission.epoch else { return false }
            if let session { s.sessions[session.id] = session }
            return true
        }
        if let session {
            if current {
                if active().contains(where: { $0.id == session.id }) { admission.hooks.connected(session) }
            } else { admission.hooks.kick(session.id) }
        }
        return current
    }
}
