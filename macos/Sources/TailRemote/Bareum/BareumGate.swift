extension HostHTTPServer {
    func bareumGate(local: Bool) -> HostResponse? {
        guard !local, bareum.blocksRemote else { return nil }
        return .error("Remote access is disabled.", status: 403)
    }
}
