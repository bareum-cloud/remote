import Foundation
@testable import TailRemote

extension HostHTTPServer {
    func useUpstreamBehavior() {
        bareum.upstreamBehaviorForTesting = true
        bareum.upstreamCookieNameForTesting = "tr_direct"
    }
}

extension HostHTTPServer {
    func allowRemoteForCookieFixture() {
        bareum.upstreamBehaviorForTesting = true
    }
}

// 시험에서도 세대 번호는 운영 코드의 규칙으로만 오른다.
extension BareumGateState {
    @MainActor
    func replace(code: String, key: Data, require: Bool) {
        var next = credentials
        if next.key != key {
            next = BareumCredentials(code: next.code, key: key, generation: next.generation + 1,
                                     openTailnet: next.openTailnet, tailnetEnabled: true)
        }
        next = next.connected(to: "fixture").replacing(code: code)
        replace(require ? next.requiringCode() : next.openingConnectedTailnet() ?? next)
    }

    func check(lane: BareumLane, ip: String, login: String?, cookie: String?,
               now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Result {
        check(lane: lane, ip: ip, login: login.map { BareumLogin(code: $0, source: .form) },
              cookies: cookie.map { [$0] } ?? [], now: now)
    }
}
