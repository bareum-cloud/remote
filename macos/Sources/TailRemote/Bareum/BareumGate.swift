import Foundation

extension HostHTTPServer {
    func bareumGate(local: Bool) -> HostResponse? {
        guard !local, bareum.blocksRemote else { return nil }
        return .error("Remote access is disabled.", status: 403)
    }

    func bareumLocalResponse(
        to request: HTTPRequest, local: Bool, port: UInt16?,
        proxyVerifier: TailscaleProxyVerifier, webRoot: URL
    ) async -> HostResponse? {
        if !local { return bareumGate(local: false) }

        if bareum.blocksRemote {
            let hasForwardingHeader = request.headers.keys.contains {
                $0 == "forwarded" || $0.hasPrefix("x-forwarded-") || $0.hasPrefix("tailscale-user-")
            }
            if !TailscaleProxyPeer.isLoopbackIP(request.clientIP) || hasForwardingHeader
                || port.map({ proxyVerifier(request.clientIP, request.clientPort, $0) }) == true {
                return bareumGate(local: false)
            }
        }
        return await BareumWebTranslations.response(to: request, webRoot: webRoot)
    }
}
