struct BareumGateState {
    static let allowsPublication = false

    #if !TAILREMOTE_RELEASE_APP
    var upstreamBehaviorForTesting = false
    #endif

    var blocksRemote: Bool {
        #if !TAILREMOTE_RELEASE_APP
        return !upstreamBehaviorForTesting
        #else
        return true
        #endif
    }
}
