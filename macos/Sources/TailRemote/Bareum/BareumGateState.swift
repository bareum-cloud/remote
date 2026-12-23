struct BareumGateState {
    static let allowsPublication = false

    #if !TAILREMOTE_RELEASE_APP
    var upstreamBehaviorForTesting = false
    var upstreamCookieNameForTesting: String?
    #endif

    var lanCookieName: String {
        #if !TAILREMOTE_RELEASE_APP
        if let upstreamCookieNameForTesting { return upstreamCookieNameForTesting }
        #endif
        return BareumIdentity.lanCookieName
    }

    var blocksRemote: Bool {
        #if !TAILREMOTE_RELEASE_APP
        return !upstreamBehaviorForTesting
        #else
        return true
        #endif
    }
}
