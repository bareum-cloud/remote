@testable import TailRemote

extension HostHTTPServer {
    func useUpstreamBehavior() {
        bareum.upstreamBehaviorForTesting = true
    }
}
