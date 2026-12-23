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
