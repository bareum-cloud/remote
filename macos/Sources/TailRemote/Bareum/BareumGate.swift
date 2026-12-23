import Foundation

private enum BareumRoute {
    case login, asset, device, control, localOnly, tailnetOnly, offer, protected, status

    static func match(_ r: HTTPRequest) -> Self? {
        let p = r.path
        switch (r.method, p) {
        case (_, "/") where r.query["token"] != nil: return r.method == "GET" ? .login : nil
        case ("POST", "/api/auth"): return .login
        case ("GET", BareumStatus.path): return .status
        case ("GET", "/api/device"): return .device
        case ("GET", "/api/control-state"), ("POST", "/api/control-state"): return .control
        case ("POST", "/api/direct"), ("POST", "/api/update/check"): return .localOnly
        case ("GET", "/api/peers"), ("POST", "/api/wake"): return .tailnetOnly
        case ("POST", "/api/offer"): return .offer
        case ("GET", "/api/status"), ("POST", "/api/update/install"),
             ("GET", "/api/clipboard"), ("POST", "/api/clipboard"),
             ("GET", "/api/drop-target"), ("POST", "/api/drop-target"),
             ("GET", "/api/files/download"), ("POST", "/api/files/upload"),
             ("POST", "/api/displays"): return .protected
        default: break
        }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 3, ["T","t"].contains(parts[1]), r.method == "GET" { return .login }
        if p.hasPrefix("/api/") {
            guard (4...5).contains(parts.count), !parts[3].isEmpty else { return nil }
            let action = parts.count == 5 ? String(parts[4]) : nil
            switch parts[2] {
            case "sessions":
                if r.method == "GET" && action == "stats" { return .protected }
                if r.method == "POST", let action, ["audio","stream","display"].contains(action) { return .protected }
            case "displays":
                if r.method == "POST" && action == "mode" { return .protected }
            default: return nil
            }
            return r.method == "DELETE" && action == nil ? .protected : nil
        }
        guard r.method == "GET" || r.method == "HEAD" else { return nil }
        if p == "/" || p.hasPrefix("/i18n/") ||
            (parts.count == 3 && parts[1] == "display" && !parts[2].isEmpty) { return .asset }
        guard parts.count == 2, ["js","css","svg","webmanifest","png","webp"].contains((p as NSString).pathExtension)
        else { return nil }
        return .asset
    }
}

extension HostHTTPServer {
    private var denied: HostResponse { .error("Remote access is disabled.", status: 403) }

    func bareumLocalResponse(to request: HTTPRequest, local: Bool, port: UInt16?,
                             proxyVerifier: TailscaleProxyVerifier, available: Bool) async -> HostResponse? {
        if bareum.upstream { return nil }
        if local {
            guard Self.isBareumLocalClient(ip: request.clientIP, headers: request.headers, verifiedProxy: {
                port.map { proxyVerifier(request.clientIP, request.clientPort, $0) } == true
            }), BareumRoute.match(request) != nil else { return denied }
            return await BareumWebTranslations.response(to: request, webRoot: webRoot)
        }
        guard bareum.installed else { return denied }
        guard available else { return nil }
        guard let ip = request.headers["x-forwarded-for"]?.components(separatedBy: ",").last?
            .trimmingCharacters(in: .whitespaces), !ip.isEmpty, let host = request.headers["host"] else { return denied }
        return await bareumGate(request, lane: .tailnet, origin: "https://" + host, ip: ip)
    }

    static func isBareumLocalClient(ip: String, headers: [String: String], verifiedProxy: () -> Bool) -> Bool {
        let hasForwardingHeader = headers.keys.contains {
            $0 == "forwarded" || $0.hasPrefix("x-forwarded-") || $0.hasPrefix("tailscale-user-")
        }
        return TailscaleProxyPeer.isLoopbackIP(ip) && !hasForwardingHeader && !verifiedProxy()
    }

    func bareumGate(_ r: HTTPRequest, lane: BareumLane, origin: String, ip: String) async -> HostResponse? {
        if bareum.upstream { return nil }
        guard bareum.installed, let route = BareumRoute.match(r), r.headers["upgrade"] == nil else { return denied }
        let unauthorized = HostResponse.error("Authentication required.", status: 401, authRequired: true)
        if !bareum.ready { return unauthorized }
        if route == .status { return denied }
        if !["GET","HEAD"].contains(r.method), !originMatches(r.headers["origin"], expected: origin) { return denied }
        var login: String?
        if route == .login {
            if r.method == "POST" {
                do {
                    let body = try await r.readBodyData(maxBytes: 4096)
                    login = (try? JSONObject.decode(body)["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                } catch { return .error("Invalid request.", status: 413) }
            } else {
                login = r.path == "/" ? r.query["token"] : String(r.path.dropFirst(3))
            }
        }
        let prefix = lane.cookie + "="
        let pair = r.headers["cookie"]?.split(separator: ";").lazy.map {
            $0.trimmingCharacters(in: .whitespaces)
        }.first { $0.hasPrefix(prefix) }
        let cookie = pair.map { String($0.dropFirst(prefix.count)) }
        let admission: BareumGateState.Admission
        switch bareum.check(lane: lane, ip: ip, login: login, cookie: cookie) {
        case .allowed(let ticket): admission = ticket
        case .unavailable, .rejected: return unauthorized
        case .limited(let retry, let clear):
            var headers = ["Retry-After": String(retry)]
            headers["Set-Cookie"] = clear
            return .error("Try again later.", status: 429, authRequired: true, extraHeaders: headers)
        }

        func decorated(_ response: HostResponse) -> HostResponse {
            guard let value = admission.header else { return response }
            var headers = response.headers
            headers["set-cookie"] = value
            return HostResponse(status: response.status, headers: headers, body: response.body, file: response.file)
        }
        if route == .login {
            if r.method == "POST" { return decorated(HostResponse(status: 200, type: "application/json", body: Data(#"{"ok":true}"#.utf8))) }
            return decorated(HostResponse(status: 302, headers: ["location": "/", "cache-control": "no-store",
                                                                   "referrer-policy": "no-referrer"]))
        }
        if lane == .tailnet && (route == .control || (route == .device && !admission.authenticated)) {
            if r.method == "POST" { await admission.hooks.end(ip) }
            var data: [String: Any] = ["viewing": await admission.hooks.viewing(ip)]
            if route == .device { data["service"] = BareumIdentity.deviceService }
            do { return decorated(try .json(data)) } catch { return .error("Device unavailable.", status: 500) }
        }
        guard admission.authenticated || route == .asset else { return decorated(unauthorized) }
        if route == .localOnly || (route == .tailnetOnly && lane == .lan) { return denied }
        if let translation = await BareumWebTranslations.response(to: r, webRoot: webRoot) { return decorated(translation) }

        if route == .offer { bareum.beginOffer() }
        let reply = await response(to: r, local: false, direct: lane == .lan, origin: origin, clientIP: ip,
                                   hostHeader: r.headers["host"], inlineStatus: admission.authenticated)
        if route == .offer {
            var session: BareumSession?
            if reply.status == 200 {
                guard let id = (try? JSONObject.decode(reply.body))?["sessionID"] as? String, !id.isEmpty else {
                    await bareum.finishOffer()
                    return .error("Invalid offer result.", status: 500)
                }
                session = BareumSession(id: id, lane: lane, ip: ip)
            }
            let current = await bareum.complete(admission, session: session)
            await bareum.finishOffer()
            guard current else {
                return .error("Retry connection.", status: 503, extraHeaders: ["Retry-After":"1"])
            }
        }
        return decorated(reply)
    }
}

enum BareumDirection {
    static func error(viewing: Bool, switching: Bool) -> ReverseControlActive? {
        viewing && !switching ? ReverseControlActive() : nil
    }

    static var conflict: HostResponse {
        .error("Another device is already controlling this host.", status: 409, code: "reverse-control")
    }
}
