import AppKit
import Foundation

struct TailRemoteCLI { // Bareum
    private static let notRunningMsg = "\(BareumIdentity.productName) is not running. Run `\(BareumIdentity.commandName) start` first." // Bareum
    typealias Request = (String, String, Data?, TimeInterval) -> LocalRequestResult // Bareum
    var request: Request = { localRequest(method: $0, path: $1, body: $2, timeout: $3) } // Bareum
    var read: @MainActor () -> BareumStatus = { BareumStatus.readLocally() } // Bareum
    var isRunning: @MainActor () -> Bool = { BareumStatusCommand.runningApp != nil } // Bareum
    var startupError: @MainActor () -> String? = { BareumStatusCommand.runningApp.flatMap { BareumHostFailure.read(for: $0) } } // Bareum
    var launch: () throws -> Int32 = launchHost // Bareum
    var launchWait: Duration = .seconds(3) // Bareum
    var stopHost: () -> Bool = terminateHosts // Bareum
    var loadDirect: () -> DirectNetworkConfig = { SettingsStore.loadDirectNetwork() } // Bareum
    var saveDirect: (DirectNetworkConfig) throws -> Void = { try SettingsStore.saveDirectNetwork($0) } // Bareum
    var emit: (String, UnsafeMutablePointer<FILE>) -> Void = { fputs($0 + "\n", $1) } // Bareum

    static func shouldHandle(_ args: [String]) -> Bool {
        guard args.count >= 2 else { return false }
        return BareumCLICommand(rawValue: args[1]) != nil // Bareum
    }

    static func activateExistingIfRunning() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let existing = NSRunningApplication
            .runningApplications(withBundleIdentifier: BareumIdentity.bundleIdentifier) // Bareum
            .contains { $0.processIdentifier != myPID }
        guard existing, let appURL = resolveAppBundleURL() else { return } // Bareum
        let status = (try? runOpen(["-a", appURL.path])) ?? 0 // Bareum
        exit(status)
    }

    @MainActor // Bareum
    static func run(_ args: [String]) -> Never {
        exit(TailRemoteCLI().execute(Array(args.dropFirst()))) // Bareum
    } // Bareum
    @MainActor // Bareum
    func execute(_ args: [String]) -> Int32 { // Bareum
        guard let cmd = args.first.flatMap(BareumCLICommand.init(rawValue:)) else { // Bareum
            out(BareumIdentity.commandHelp) // Bareum
            return 2 // Bareum
        } // Bareum
        let rest = Array(args.dropFirst()) // Bareum
        if let code = BareumStatusCommand.run(cmd, args: rest, isRunning: isRunning, request: { // Bareum
            guard case .response(200, let data) = request("GET", BareumStatus.path, nil, 0.75) else { return nil } // Bareum
            return data // Bareum
        }, startupError: startupError, read: read, launch: launch, launchWait: launchWait, emit: out) { return code } // Bareum
        switch cmd {
        case .help, .longHelp, .shortHelp: // Bareum
            out(BareumIdentity.commandHelp) // Bareum
            return 0 // Bareum
        case .start: return runStart(args: rest) // Bareum
        case .stop: return runStop() // Bareum
        case .url: return runURL() // Bareum
        case .status: return runStatus() // Bareum
        case .update: return runUpdate() // Bareum
        case .display: return runDisplay(args: rest) // Bareum
        case .direct: return runDirect(args: rest) // Bareum
        case .wake: return runWake(args: rest) // Bareum
        } // Bareum
    } // Bareum
    private static func launchHost() throws -> Int32 { // Bareum
        guard let app = resolveAppBundleURL() else { return 1 } // Bareum
        return try runOpen(["-g", "-a", app.path, "--args", "--headless"]) // Bareum
    } // Bareum

    // MARK: - Commands

    @inline(never)
    private func runStart(args: [String]) -> Int32 { // Bareum
        if let status = fetchStatus(), rawStr(status, "url") != nil {
            return emitStatus(status, includePeers: false)
        }

        guard let appURL = Self.resolveAppBundleURL() else { return fail("Could not locate \(BareumIdentity.bundleName).") } // Bareum
        do {
            _ = try Self.runOpen(["-g", "-a", appURL.path, "--args", "--headless"]) // Bareum
        } catch {
            return fail("Could not launch \(BareumIdentity.productName): " + error.localizedDescription) // Bareum
        }

        var lastStatus: NSDictionary?
        for _ in 0..<60 {
            if let status = fetchStatus() {
                lastStatus = status
                if let url = rawStr(status, "url"), !url.isEmpty {
                    return emitStatus(status, includePeers: false)
                }
                if let err = rawStr(status, "networkError"), !err.isEmpty {
                    return emitStatus(status, includePeers: false)
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        if let lastStatus {
            return emitStatus(lastStatus, includePeers: false)
        }
        return failC("Timed out waiting for \(BareumIdentity.productName) host on \(TSAccess.localAuthority).") // Bareum
    }

    @inline(never)
    private func runStop() -> Int32 { // Bareum
        out(stopHost() ? "Stopped \(BareumIdentity.productName)." : "\(BareumIdentity.productName) is not running.") // Bareum
        return 0
    }

    private static func terminateHosts() -> Bool { // Bareum
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: BareumIdentity.bundleIdentifier) // Bareum
        let myPID = ProcessInfo.processInfo.processIdentifier // Bareum
        return running.filter { $0.processIdentifier != myPID }.map { $0.terminate() }.contains(true) // Bareum
    } // Bareum
    @inline(never)
    private func runURL() -> Int32 { // Bareum
        guard let status = fetchStatus() else {
            return fail(Self.notRunningMsg) // Bareum
        }
        guard let url = rawStr(status, "url"), !url.isEmpty else {
            return fail(rawStr(status, "networkError") ?? "Tailscale HTTPS URL is not ready yet.")
        }
        out(url)
        return 0
    }

    @inline(never)
    private func runStatus() -> Int32 { // Bareum
        guard let status = fetchStatus() else {
            writeLine("Status:   Not running", stderr) // Bareum
            emitPeers(stream: stderr)
            writeLine("\nAction required:\n  - \(BareumIdentity.productName) is not running. Run `\(BareumIdentity.commandName) start`.", stderr) // Bareum
            return 1
        }
        return emitStatus(status, includePeers: true)
    }

    @inline(never)
    private func runUpdate() -> Int32 { // Bareum
        switch request("POST", "/api/update/check", nil, 15) { // Bareum
        case .notRunning:
            return fail(Self.notRunningMsg) // Bareum
        case .transportError(let message):
            return fail(message)
        case .response(let code, let data):
            guard code == 200, let obj = parseJSON(data) else {
                return fail(extractError(data) ?? "Could not check for updates.")
            }
            if (obj["ok"] as? Bool) == false {
                return fail(str(obj, "error") ?? "Could not check for updates.")
            }
            let update = dictVal(obj, "update")
            let current = rawStr(update, "current") ?? ""
            let available = rawStr(update, "available") ?? ""
            let state = rawStr(update, "state") ?? "idle"
            if available.isEmpty || available == current || state == "idle" {
                if current.isEmpty {
                    out("Up to date.") // Bareum
                } else {
                    out("Up to date (" + current + ").")
                }
                return 0
            }

            switch request("POST", "/api/update/install", nil, 15) { // Bareum
            case .notRunning:
                return fail(Self.notRunningMsg) // Bareum
            case .transportError(let message):
                return fail(message)
            case .response(let installCode, let installData):
                guard installCode == 200 else {
                    return fail(extractError(installData) ?? "Could not start update.")
                }
                out("Updating " + current + " -> " + available + "...")
                return 0
            }
        }
    }

    @inline(never)
    private func discoverPeerLines() -> (lines: [String], error: String?) { // Bareum
        do {
            let nodes = try TSAccess.peersSync()
            let peers = try PeerDiscovery.discoverSync(recent: [:], nodes: nodes)
            var byID: [String: TSAccess.Node] = [:]
            for n in nodes { byID[n.ID] = n }
            var lines: [String] = []
            for peer in peers {
                let node = byID[peer.id]
                let url = node?.url?.absoluteString ?? ""
                var meta = ""
                if let os = node?.OS, !os.isEmpty { appendMeta(&meta, os) }
                appendMeta(&meta, peer.available ? "online" : "offline")
                if peer.available {
                    let path = peer.networkPath ?? ""
                    let ms = peer.latencyMs.map { String($0) + "ms" } ?? ""
                    if !path.isEmpty && !ms.isEmpty {
                        appendMeta(&meta, path + " " + ms)
                    } else if !path.isEmpty {
                        appendMeta(&meta, path)
                    } else if !ms.isEmpty {
                        appendMeta(&meta, ms)
                    }
                }
                var summary = peer.name + " (" + meta + ")"
                if !url.isEmpty { summary += ": " + url }
                lines.append(summary)
            }
            return (lines, nil)
        } catch {
            return ([], error.localizedDescription)
        }
    }

    @inline(never)
    private func runDisplay(args: [String]) -> Int32 { // Bareum
        guard let raw = args.first else { // Bareum
            return failC("Usage: \(BareumIdentity.commandName) display add --width W --height H [--hidpi] | remove") // Bareum
        }
        guard let action = BareumCLICommand.Display(rawValue: raw) else { // Bareum
            return fail("Unknown display subcommand: " + raw) // Bareum
        } // Bareum
        switch action {
        case .add: // Bareum
            let width = intFlag("--width", in: args) ?? 1920
            let height = intFlag("--height", in: args) ?? 1080
            let hiDPI = args.contains("--hidpi")
            let json = "{\"width\":" + String(width) + ",\"height\":" + String(height)
                + ",\"hiDPI\":" + (hiDPI ? "true" : "false") + "}"
            let result = request("POST", "/api/displays", Data(json.utf8), 5) // Bareum
            guard case .response(let code, let data) = result, code == 200,
                  let obj = parseJSON(data) else {
                return failRequest(result, fallback: "Could not create virtual display.")
            }
            let w = optInt(obj, "width") ?? width
            let h = optInt(obj, "height") ?? height
            let pw = optInt(obj, "pixelWidth") ?? w
            let ph = optInt(obj, "pixelHeight") ?? h
            outKV("Display:  ", dims(w, h) + " (" + dims(pw, ph) + " px)")
            return 0

        case .remove: // Bareum
            var virtualID: String?
            if let status = fetchStatus() {
                for d in dictsVal(status, "displays") where boolVal(d, "isVirtual") {
                    virtualID = rawStr(d, "id")
                    break
                }
            }
            guard let id = virtualID else {
                return failC("No virtual display found.") // Bareum
            }
            let result = request("DELETE", "/api/displays/" + id, nil, 5) // Bareum
            guard case .response(let code, _) = result, code == 200 else {
                return failRequest(result, fallback: "Could not remove virtual display.")
            }
            out("Display:  removed") // Bareum
            return 0

        }
    }

    @inline(never)
    private func runDirect(args: [String]) -> Int32 { // Bareum
        guard let raw = args.first else { // Bareum
            return failC("Usage: \(BareumIdentity.commandName) direct on [--port N] | off | rotate-token") // Bareum
        }
        guard let action = BareumCLICommand.Direct(rawValue: raw) else { // Bareum
            return fail("Unknown direct subcommand: " + raw) // Bareum
        } // Bareum
        var setEnabled: Bool?
        var setPort: Int?
        var rotateToken = false
        let json: String
        switch action {
        case .on: // Bareum
            setEnabled = true
            setPort = intFlag("--port", in: args)
            if let p = setPort {
                json = "{\"enabled\":true,\"port\":" + String(p) + "}"
            } else {
                json = "{\"enabled\":true}"
            }
        case .off: // Bareum
            setEnabled = false
            json = "{\"enabled\":false}"
        case .rotateToken: // Bareum
            rotateToken = true
            json = "{\"rotateToken\":true}"
        }

        let result = request("POST", "/api/direct", Data(json.utf8), 10) // Bareum
        switch result {
        case .notRunning:
            var cfg = loadDirect() // Bareum
            if let enabled = setEnabled { cfg.enabled = enabled }
            if let port = setPort {
                guard DirectNetworkConfig.isValidPort(port) else {
                    return failC(BareumIdentity.directPortError) // Bareum
                }
                cfg.port = UInt16(port)
            }
            if rotateToken || (cfg.enabled && cfg.token.isEmpty) {
                cfg.token = DirectNetworkConfig.generateToken()
            }
            do {
                try saveDirect(cfg) // Bareum
            } catch {
                return fail(error.localizedDescription)
            }
            if let text = BareumStatus().directResultText(enabled: cfg.enabled) { out(text); return 0 } // Bareum
            var urls: [String] = []
            for iface in DirectNetwork.interfaces() {
                urls.append(DirectNetwork.shareURL(ip: iface.address, port: cfg.port, token: cfg.token))
            }
            let state = cfg.enabled ? "enabled" : "disabled"
            outKV("Direct:   ", state + " (port " + String(cfg.port) + "; starts on next `\(BareumIdentity.commandName) start`)") // Bareum
            if cfg.enabled, !urls.isEmpty { printSectionC("URLs:", urls) }
            return 0
        case .transportError(let message):
            return fail(message)
        case .response(let code, let data):
            guard code == 200, let obj = parseJSON(data) else {
                return fail(extractError(data) ?? "Could not update Direct Network settings.")
            }
            let enabled = boolVal(obj, "enabled")
            if let text = BareumStatus().directResultText(enabled: enabled) { out(text); return 0 } // Bareum
            let port = optInt(obj, "port") ?? Int(DirectNetworkConfig.defaultPort)
            let state = enabled ? "enabled" : "disabled"
            outKV("Direct:   ", state + " (port " + String(port) + ")")
            let urls = strsVal(obj, "urls")
            if enabled, !urls.isEmpty { printSectionC("URLs:", urls) }
            return 0
        }
    }

    @inline(never)
    private func runWake(args: [String]) -> Int32 { // Bareum
        var target: String?
        var broadcastOverride: String?
        var i = 0
        while i < args.count {
            let arg = args[i]
            if arg == "--broadcast" {
                guard i + 1 < args.count else {
                    return failC("Missing IPv4 address after --broadcast.")
                }
                broadcastOverride = args[i + 1]
                i += 2
            } else if arg == "--help" || arg == "-h" {
                out("Usage: \(BareumIdentity.commandName) wake <peer|mac> [--broadcast <ip>]") // Bareum
                return 0
            } else if arg.hasPrefix("-") {
                return fail("Unknown flag: " + arg)
            } else if target == nil {
                target = arg
                i += 1
            } else {
                return fail("Unexpected argument: " + arg)
            }
        }
        guard let target, !target.isEmpty else {
            return failC("Usage: \(BareumIdentity.commandName) wake <peer|mac> [--broadcast <ip>]") // Bareum
        }
        if let broadcastOverride, !WakeOnLAN.isValidBroadcastIPv4(broadcastOverride) {
            return fail("Invalid broadcast IPv4 address: " + broadcastOverride)
        }

        let cached = WakeOnLAN.findCachedPeer(matching: target)
        let targetInterfaces = WakeOnLAN.resolveInterfaces(for: target, cached: cached)
        let rawMAC = WakeOnLAN.normalizeMAC(target)
        let localName = Host.current().localizedName ?? "this Mac"

        if targetInterfaces.isEmpty {
            if let rawMAC {
                do {
                    try WakeOnLAN.sendMagicPacket(mac: rawMAC, broadcast: broadcastOverride)
                    out("Wake packet sent via " + localName + " (" + rawMAC + ").")
                    return 0
                } catch {
                    return fail(error.localizedDescription)
                }
            }
            return fail("No cached MAC address found for '" + target + "'. Run `\(BareumIdentity.commandName) status` while the peer is online first, or pass a MAC address (XX:XX:XX:XX:XX:XX).") // Bareum
        }

        do {
            let localLANs = WakeOnLAN.activeLANInterfaces()
            let hasLocalMatch = targetInterfaces.contains {
                WakeOnLAN.matchesSubnet(interfaces: localLANs, subnet: $0.subnet, ip: $0.ip)
            }
            let onlinePeers = hasLocalMatch ? [] : ((try? PeerDiscovery.discoverSync(recent: [:])) ?? [])
            let wakeResult = try WakeOnLAN.wakeInterfaces(
                targetInterfaces,
                broadcastOverride: broadcastOverride,
                onlinePeers: onlinePeers,
                localDeviceName: localName,
                localLANs: localLANs
            )
            out("Wake packet sent via " + wakeResult.via + " (" + wakeResult.mac + ").")
            return 0
        } catch {
            return fail(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    @inline(never)
    private func emitStatus(_ status: NSDictionary, includePeers: Bool) -> Int32 { // Bareum
        let screenRecording = boolVal(status, "screenRecording")
        let accessibility = boolVal(status, "accessibility")
        let url = rawStr(status, "url")
        let networkError = rawStr(status, "networkError")
        let displays = dictsVal(status, "displays")
        let direct = dictVal(status, "direct")
        let directEnabled = boolVal(direct, "enabled")
        let directURLs = strsVal(direct, "urls")
        let directPort = optInt(direct, "port") ?? Int(DirectNetworkConfig.defaultPort)
        let update = dictVal(status, "update")
        let version = rawStr(update, "current") ?? rawStr(update, "currentVersion")
        let availableVersion = rawStr(update, "available")

        var actions: [String] = []
        if !screenRecording {
            actions.append("Enable Screen Recording for \(BareumIdentity.productName) in System Settings -> Privacy & Security -> Screen Recording.") // Bareum
        }
        if !accessibility {
            actions.append("Enable Accessibility for \(BareumIdentity.productName) in System Settings -> Privacy & Security -> Accessibility.") // Bareum
        }
        let tailscaleReady = url?.isEmpty == false && networkError == nil
        let directReady = directEnabled && boolVal(direct, "listening") && !directURLs.isEmpty && direct?["error"] == nil
        if !tailscaleReady && !directReady {
            actions.append(rawStr(direct, "error") ?? networkError ?? "Connect Tailscale and enable HTTPS on your tailnet, or enable Direct Network (`\(BareumIdentity.commandName) direct on`).") // Bareum
        }
        if displays.isEmpty {
            actions.append("No display detected. Run `\(BareumIdentity.commandName) display add --width 1920 --height 1080 --hidpi` to create a virtual display.") // Bareum
        }

        let ready = actions.isEmpty
        let sessions = dictsVal(status, "sessions")
        var hints: [String] = []
        if !sessions.isEmpty {
            var hasRelay = false
            var relayedRegions: [String] = []
            for sess in sessions {
                guard let path = rawStr(sess, "networkPath"), path.hasPrefix("relay:") else { continue }
                hasRelay = true
                let region = String(path.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !region.isEmpty && !relayedRegions.contains(region) {
                    relayedRegions.append(region)
                }
            }
            if hasRelay {
                relayedRegions = relayedRegions.insertionSorted(by: <)
                let derp = relayedRegions.isEmpty ? "DERP" : "DERP (" + relayedRegions.joined(separator: ", ") + ")"
                hints.append("Active session is relayed via " + derp + ". Run `tailscale netcheck` and check proxy bypass (Tailscale app, 100.64.0.0/10, fd7a:115c:a1e0::/48), IPv6, or router UPnP/NAT-PMP.")
            }
        }

        outKV("Device:   ", rawStr(status, "name") ?? "Mac")
        if let version, !version.isEmpty {
            if let availableVersion, !availableVersion.isEmpty, availableVersion != version {
                outKV("Version:  ", version + " (" + availableVersion + " available; run `\(BareumIdentity.commandName) update`)") // Bareum
            } else {
                outKV("Version:  ", version)
            }
        }
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let osStr = String(osVer.majorVersion) + "." + String(osVer.minorVersion) + "." + String(osVer.patchVersion)
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif
        let codecList = strsVal(status, "codecs").joined(separator: ",")
        outKV("Host:     ", "macOS " + osStr + " (" + arch + "), codecs=" + (codecList.isEmpty ? "none" : codecList))
        out(ready ? "Status:   Ready" : "Status:   Action required") // Bareum
        outKV("URL:      ", url ?? "(unavailable)")
        if directEnabled {
            printSection("Direct:   enabled (port " + String(directPort) + ")", directURLs)
        } else {
            out("Direct:   disabled") // Bareum
        }
        if displays.isEmpty {
            out("Displays: none") // Bareum
        } else {
            var lines: [String] = []
            for d in displays { lines.append(formatDisplayLine(d)) }
            printSectionC("Displays:", lines)
        }
        let connections = optInt(status, "connections") ?? 0
        if !sessions.isEmpty {
            var lines: [String] = []
            for s in sessions { lines.append(formatSessionLine(s)) }
            printSectionC("Sessions:", lines)
        } else if connections > 0 {
            outKV("Sessions: ", String(connections))
        } else {
            out("Sessions: none") // Bareum
        }
        if let lastErr = str(status, "lastSessionError") {
            outKV("LastError: ", lastErr)
        }
        if let dispErr = str(status, "displayError") {
            outKV("DisplayErr: ", dispErr)
        }
        if includePeers {
            emitPeers(stream: stdout)
        }
        if !actions.isEmpty { printSectionC("\nAction required:", actions) }
        if !hints.isEmpty { printSectionC("\nHints:", hints) }
        if let helpURL = BareumIdentity.helpURL, !actions.isEmpty || !hints.isEmpty { // Bareum
            out("\nHelp:     \(helpURL.absoluteString)") // Bareum
        }
        return 0
    }

    @inline(never)
    private func emitPeers(stream: UnsafeMutablePointer<FILE>) { // Bareum
        let peers = discoverPeerLines()
        if let error = peers.error, !error.isEmpty {
            writeLine("Peers:    unavailable (" + error + ")", stream)
        } else if peers.lines.isEmpty {
            writeLine("Peers:    none", stream) // Bareum
        } else {
            printSectionC("Peers:", peers.lines, stream: stream)
        }
    }

    @inline(never) private func parseJSON(_ data: Data?) -> NSDictionary? { // Bareum
        data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? NSDictionary }
    }
    @inline(never) private func val(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> Any? { // Bareum
        dict?[String(cString: key)]
    }
    @inline(never) private func rawStr(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> String? { // Bareum
        val(dict, key) as? String
    }
    @inline(never) private func str(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> String? { // Bareum
        guard let raw = (val(dict, key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }
    @inline(never) private func boolVal(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> Bool { // Bareum
        (val(dict, key) as? Bool) == true
    }
    @inline(never) private func optInt(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> Int? { // Bareum
        val(dict, key) as? Int
    }
    @inline(never) private func intVal(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> Int { // Bareum
        let v = val(dict, key)
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d.rounded()) }
        return 0
    }
    @inline(never) private func dictVal(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> NSDictionary? { // Bareum
        val(dict, key) as? NSDictionary
    }
    @inline(never) private func dictsVal(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> [NSDictionary] { // Bareum
        val(dict, key) as? [NSDictionary] ?? []
    }
    @inline(never) private func strsVal(_ dict: NSDictionary?, _ key: UnsafePointer<CChar>) -> [String] { // Bareum
        val(dict, key) as? [String] ?? []
    }
    @inline(never) private func appendMeta(_ dst: inout String, _ part: String) { // Bareum
        if !dst.isEmpty { dst += ", " }
        dst += part
    }
    @inline(never) private func appendMetaC(_ dst: inout String, _ part: UnsafePointer<CChar>) { // Bareum
        appendMeta(&dst, String(cString: part))
    }
    @inline(never) private func dims(_ w: Int, _ h: Int) -> String { // Bareum
        String(w) + "x" + String(h)
    }
    @inline(never) private func writeLine(_ line: String, _ stream: UnsafeMutablePointer<FILE>) { // Bareum
        emit(line, stream) // Bareum
    } // Bareum
    @inline(never) private func out(_ line: String) { writeLine(line, stdout) } // Bareum
    @inline(never) private func outKV(_ prefix: UnsafePointer<CChar>, _ value: String) { // Bareum
        out(String(cString: prefix) + value) // Bareum
    } // Bareum

    @inline(never)
    private func printSection(_ header: String, _ items: [String], stream: UnsafeMutablePointer<FILE> = stdout) { // Bareum
        writeLine(header, stream)
        for item in items {
            writeLine("  - " + item, stream) // Bareum
        }
    }

    @inline(never)
    private func printSectionC(_ header: UnsafePointer<CChar>, _ items: [String], stream: UnsafeMutablePointer<FILE> = stdout) { // Bareum
        printSection(String(cString: header), items, stream: stream) // Bareum
    }

    @inline(never)
    private func formatDisplayLine(_ display: NSDictionary) -> String { // Bareum
        let name = str(display, "name") ?? str(display, "id") ?? "Display"
        let width = intVal(display, "width"), height = intVal(display, "height")
        let pixelWidth = intVal(display, "pixelWidth"), pixelHeight = intVal(display, "pixelHeight")
        let hz = intVal(display, "refreshRate")

        var meta = ""
        if width > 0 && height > 0 { appendMeta(&meta, dims(width, height)) }
        if pixelWidth > 0 && pixelHeight > 0 && (pixelWidth != width || pixelHeight != height) {
            appendMeta(&meta, dims(pixelWidth, pixelHeight) + " px")
        }
        if hz > 0 { appendMeta(&meta, String(hz) + "Hz") }
        if boolVal(display, "primary") { appendMetaC(&meta, "primary") }
        if boolVal(display, "isVirtual") { appendMetaC(&meta, "virtual") }
        if boolVal(display, "hdr") { appendMetaC(&meta, "HDR") }
        if let gpu = str(display, "gpu") { appendMeta(&meta, gpu) }
        return meta.isEmpty ? name : name + " (" + meta + ")"
    }

    @inline(never)
    private func formatSessionLine(_ session: NSDictionary) -> String { // Bareum
        let width = intVal(session, "width"), height = intVal(session, "height")
        let fps = intVal(session, "fps")
        let isDirect = boolVal(session, "direct")

        var meta = ""
        if width > 0 && height > 0 { appendMeta(&meta, dims(width, height)) }
        if fps > 0 { appendMeta(&meta, String(fps) + "fps") }
        if let enc = str(session, "encoder") ?? str(session, "codec") { appendMeta(&meta, enc) }
        if let path = str(session, "networkPath") { appendMeta(&meta, path) }
        else if isDirect { appendMetaC(&meta, "direct") }
        if let state = str(session, "connectionState") { appendMeta(&meta, state) }
        if let ice = str(session, "iceState"), ice != "connected" { appendMeta(&meta, "ice=" + ice) }
        if session["framesEncoded"] is NSNumber { appendMeta(&meta, "frames=" + String(intVal(session, "framesEncoded"))) }
        if !meta.isEmpty { return meta }
        return str(session, "id") ?? "active"
    }

    enum LocalRequestResult { // Bareum
        case response(Int, Data?)
        case notRunning
        case transportError(String)
    }

    @inline(never)
    private func failRequest(_ result: LocalRequestResult, fallback: UnsafePointer<CChar>) -> Int32 { // Bareum
        if case .transportError(let msg) = result { return fail(msg) }
        if case .response(_, let data) = result, let err = extractError(data) { return fail(err) }
        return failC(fallback)
    }

    @inline(never)
    private func fetchStatus() -> NSDictionary? { // Bareum
        guard case .response(let code, let data) = request("GET", "/api/status", nil, 5), // Bareum
              code == 200 else { return nil }
        return parseJSON(data)
    }

    @inline(never)
    private static func localRequest(method: String, path: String, body: Data?, timeout: TimeInterval) -> LocalRequestResult { // Bareum
        guard let url = URL(string: "http://\(TSAccess.localAuthority)" + path) else { return .transportError("Invalid local API URL.") } // Bareum
        let methodStr = method // Bareum
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = methodStr
        if let localKey = LocalKeyStore.read() {
            req.setValue(localKey, forHTTPHeaderField: LocalKeyStore.headerName)
        }
        if methodStr != "GET" && methodStr != "HEAD" {
            req.setValue("http://\(TSAccess.localAuthority)", forHTTPHeaderField: "Origin") // Bareum
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        var result: LocalRequestResult = .transportError("Could not reach local \(BareumIdentity.productName) host.") // Bareum
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let http = response as? HTTPURLResponse {
                result = .response(http.statusCode, data)
            } else if let urlErr = error as? URLError, urlErr.code == .cannotConnectToHost {
                result = .notRunning
            } else {
                result = .transportError(error?.localizedDescription ?? "Could not reach local \(BareumIdentity.productName) host.") // Bareum
            }
            sem.signal()
        }.resume()
        sem.wait()
        return result
    }

    @inline(never)
    private static func runOpen(_ arguments: [String]) throws -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice // Bareum
        proc.standardError = FileHandle.nullDevice // Bareum
        try proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    @inline(never)
    private static func resolveAppBundleURL() -> URL? { BareumIdentity.locateApp() } // Bareum

    @inline(never)
    private func intFlag(_ flag: UnsafePointer<CChar>, in args: [String]) -> Int? { // Bareum
        guard let idx = args.firstIndex(of: String(cString: flag)), idx + 1 < args.count else { return nil }
        return Int(args[idx + 1])
    }

    @inline(never)
    private func extractError(_ data: Data?) -> String? { // Bareum
        rawStr(parseJSON(data), "error")
    }

    @inline(never)
    private func fail(_ message: String) -> Int32 { // Bareum
        writeLine("Error: " + message, stderr) // Bareum
        return 1
    }

    @inline(never)
    private func failC(_ message: UnsafePointer<CChar>) -> Int32 { // Bareum
        fail(String(cString: message)) // Bareum
    }
}
