import ServiceManagement
import XCTest
@testable import TailRemote

private final class BareumCLIRequestFixture: URLProtocol {
    static let key = String(repeating: "a", count: LocalKeyStore.keyHexLength)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        XCTAssertEqual(request.value(forHTTPHeaderField: LocalKeyStore.headerName), Self.key)
        let expectedOrigin = request.httpMethod == "POST" ? TSAccess.localURL.absoluteString : nil
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), expectedOrigin)
        let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class BareumCLITests: XCTestCase {
    private var cli = TailRemoteCLI()
    private let sample = "A3K9M7"
    private let address = "https://host.example:7453"
    private let lan = "http://192.0.2.10:7454"
    private let absent = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .absent)
    private var output = [String]()
    private var errors = [String]()
    private var paths = [String]()
    private var gate = BareumStatus(server: .listening, remoteBlocked: false)
    private var details: TailRemoteCLI.LocalRequestResult = .notRunning

    private func prepare(enabled: Bool = true, local: Bool = true, url: String? = nil, login: Bool = true) throws {
        gate.original = absent
        let body: [String: Any] = [
            "name": "Desk", "url": url ?? address, "update": ["current": "1.2.1"], "localSettings": local,
            "screenRecording": true, "accessibility": true, "codecs": ["h264"],
            "displays": [["id": "fixture", "name": "Panel", "width": 800, "height": 600, "isVirtual": true]],
            "connections": 2, "launchAtLogin": login,
            "direct": ["enabled": enabled, "listening": enabled, "port": 7454, "token": sample,
                       "urls": [lan + "/t/" + sample, "http://198.51.100.10:7454/t/" + sample]]
        ]
        details = .response(200, try JSONSerialization.data(withJSONObject: body))
        cli.bareum.root = false
        cli.bareum.loginStatus = { .notRegistered }
        cli.isRunning = { true }
        cli.startupError = { nil }
        cli.launch = { XCTFail(); return 1 }
        cli.read = { [absent] in BareumStatus(original: absent) }
        cli.loadDirect = { XCTFail(); return DirectNetworkConfig() }
        cli.discoverPeers = { ([], nil) }
        cli.request = { [unowned self] method, path, body, _ in
            XCTAssertEqual(method, "GET")
            XCTAssertNil(body)
            paths.append(path)
            if path == BareumStatus.path { return .response(200, try? JSONEncoder().encode(gate)) }
            XCTAssertEqual(path, "/api/status")
            return details
        }
        cli.emit = { [unowned self] line, stream in
            if stream == stdout { output.append(line) } else { errors.append(line) }
        }
    }

    private func labels(_ lines: [String]) -> [String] {
        lines.filter { !$0.hasPrefix(" ") }.map { String($0.prefix(while: { $0 != ":" })) }
    }

    func testStatusUsesTailRemoteOrderAndWritesLocalAccessDetailsLast() throws {
        try prepare()
        gate.original.app = .present
        XCTAssertEqual(cli.execute(["status"]), 0)
        XCTAssertEqual(labels(output), ["Device", "Version", "Host", "Status", "URL", "Direct", "Displays",
                                        "Sessions", "Peers", "TailRemote", "Access code", "Launch at Login"])
        XCTAssertTrue(output.contains("URL:      " + address))
        XCTAssertTrue(output.contains("  - " + lan + "/t/" + sample))
        XCTAssertTrue(output.contains("  - http://198.51.100.10:7454/t/" + sample))
        XCTAssertTrue(output.contains("Access code: " + sample))
        XCTAssertTrue(output.contains("Launch at Login: on"))
        XCTAssertTrue(output.contains { $0.contains("LAN requires its own code. Tailscale access opens without a code.") })
        XCTAssertTrue(errors.isEmpty)
    }

    func testStatusStillShowsTailnetAndCodeWithLANOff() throws {
        try prepare(enabled: false)
        XCTAssertEqual(cli.execute(["status"]), 0)
        XCTAssertTrue(output.contains("Direct:   disabled"))
        XCTAssertTrue(output.contains("URL:      " + address))
        XCTAssertTrue(output.contains("Access code: " + sample))
        XCTAssertFalse(output.joined().contains(lan))
        XCTAssertFalse(labels(output).contains("TailRemote"))
        XCTAssertTrue(errors.isEmpty)
    }

    func testStatusFailsClosedWithoutLocalAuthenticationAndDoesNotEchoErrors() throws {
        try prepare(local: false)
        for reply in [details, .response(403, Data(sample.utf8)), .transportError(sample),
                      .response(200, Data("{}".utf8)), .notRunning] {
            details = reply
            errors = []
            XCTAssertEqual(cli.execute(["status"]), 1)
            XCTAssertEqual(errors.first, "Status:   Not running")
            XCTAssertFalse((output + errors).joined().contains(sample))
        }
    }

    func testStatusDoesNotEchoCodeInErrorFields() throws {
        try prepare()
        let body: [String: Any] = ["localSettings": true, "lastSessionError": lan + "/t/" + sample,
                                   "displayError": sample, "networkError": sample, "direct": ["token": sample]]
        details = .response(200, try JSONSerialization.data(withJSONObject: body))
        XCTAssertEqual(cli.execute(["status"]), 0)
        XCTAssertTrue(output.contains("Access code: " + sample))
        XCTAssertFalse((output.filter { !$0.hasPrefix("Access code: ") } + errors).joined().contains(sample))
    }

    func testStatusDoesNotDiscloseCodeWhenAccessIsBlocked() throws {
        try prepare()
        for review in [true, false] {
            output = []
            gate.needsReview = review
            gate.remoteBlocked = !review
            XCTAssertEqual(cli.execute(["status"]), 0)
            XCTAssertTrue(output.contains("Status:   Action required"))
            XCTAssertFalse((output + errors).joined().contains(sample))
        }
    }

    func testEveryLocalRequestRequiresAKeyAndUsesOnlyTheLocalHost() throws {
        for path in [BareumStatus.path, "/api/status", "/api/direct", "/api/displays", "/api/displays/1",
                     "/api/update/check", "/api/update/install", "/future/path"] {
            let url = try XCTUnwrap(BareumCLI.localURL(path))
            XCTAssertEqual(url.absoluteString, TSAccess.localURL.absoluteString + path)
            guard case .notRunning = BareumCLI.localRequest("GET", path, nil, 1, root: false, readKey: { nil }) else {
                return XCTFail(path)
            }
        }
        for path in ["@host.example/api", "//host.example/path", "http://host.example/", ":5000/"] {
            XCTAssertNil(BareumCLI.localURL(path))
            guard case .transportError = BareumCLI.localRequest("GET", path, nil, 1, root: false,
                                                                 readKey: { XCTFail(); return nil })
                else { return XCTFail(path) }
        }
        let config = BareumCLI.localConfiguration
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(config.connectionProxyDictionary?.isEmpty, true)
    }

    func testLocalRequestRejectsRootAndMalformedKeysAndAddsOrigin() {
        let config = BareumCLI.localConfiguration
        config.protocolClasses = [BareumCLIRequestFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let path = "/api/direct"
        guard case .transportError(let message) = BareumCLI.localRequest("POST", path, nil, 1, root: true, readKey: {
            XCTFail("Root must be rejected before reading the key.")
            return BareumCLIRequestFixture.key
        }, session: session) else { return XCTFail("Root request was not rejected.") }
        XCTAssertEqual(message, BareumCLI.rootError)
        let malformed = String(repeating: "g", count: LocalKeyStore.keyHexLength)
        guard case .notRunning = BareumCLI.localRequest("POST", path, nil, 1, root: false,
                                                        readKey: { malformed }, session: session) else {
            return XCTFail("Malformed key was not rejected.")
        }
        for method in ["GET", "POST"] {
            guard case .response(204, _) = BareumCLI.localRequest(method, path, nil, 1, root: false,
                                                                 readKey: { BareumCLIRequestFixture.key }, session: session) else {
                return XCTFail("Fixture did not receive the \(method) request.")
            }
        }
    }

    func testLocalRedirectDelegateRejectsRedirects() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: TSAccess.localURL)
        for target in [TSAccess.localURL.appendingPathComponent("redirect"), URL(string: address)!] {
            let response = try XCTUnwrap(HTTPURLResponse(url: TSAccess.localURL, statusCode: 307,
                                                         httpVersion: nil, headerFields: ["Location": target.absoluteString]))
            let completion = expectation(description: "Redirect refused")
            BareumCLI.LocalOnly().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                             newRequest: URLRequest(url: target)) { request in
                XCTAssertNil(request)
                completion.fulfill()
            }
            wait(for: [completion], timeout: 1)
        }
    }

    func testRootCannotReachCredentialCommands() throws {
        try prepare()
        cli.bareum.root = true
        cli.isRunning = { XCTFail(); return true }
        for args in [["status"], ["start"], ["url"], ["update"], ["display", "add"], ["display", "remove"],
                     ["direct", "on"], ["direct", "off"], ["direct", "rotate-token"]] {
            XCTAssertEqual(cli.execute(args), 1)
        }
        XCTAssertTrue(paths.isEmpty && output.isEmpty)
        XCTAssertTrue(errors.allSatisfy { $0.contains("root") && !$0.contains(sample) })
    }

    func testStartWaitsForURLThenUsesStatusFormatWithoutPeers() throws {
        try prepare(url: "")
        let starting = details
        try prepare()
        let ready = details
        var replies = [TailRemoteCLI.LocalRequestResult.notRunning, starting, ready]
        var launches = 0
        cli.isRunning = { false }
        cli.launch = { launches += 1; return 0 }
        let gateData = try JSONEncoder().encode(gate)
        cli.request = { _, path, _, _ in
            if path == BareumStatus.path { return .response(200, gateData) }
            XCTAssertEqual(path, "/api/status")
            return replies.isEmpty ? .notRunning : replies.removeFirst()
        }
        XCTAssertEqual(cli.execute(["start", "--headless"]), 0)
        XCTAssertEqual(launches, 1)
        XCTAssertTrue(replies.isEmpty)
        XCTAssertEqual(labels(output), ["Device", "Version", "Host", "Status", "URL", "Direct", "Displays", "Sessions"])
        XCTAssertTrue(output.contains("URL:      " + address))
    }

    func testStartTimeoutAndURLKeepTailRemoteExitValues() throws {
        try prepare()
        XCTAssertEqual(cli.execute(["url"]), 0)
        XCTAssertEqual(output, [address])
        output = []
        try prepare(url: "")
        XCTAssertEqual(cli.execute(["url"]), 1)
        XCTAssertEqual(errors.last, "Error: Tailscale HTTPS URL is not ready yet.")
        cli.isRunning = { false }
        cli.launch = { 0 }
        cli.launchWait = .zero
        details = .notRunning
        XCTAssertEqual(cli.execute(["start"]), 1)
        XCTAssertTrue(errors.last?.hasPrefix("Error: Timed out waiting for Bareum Remote host") == true)
    }

    func testManagementArgumentsOutputsAndExitValues() throws {
        try prepare()
        let reply = details
        let gateData = try JSONEncoder().encode(gate)
        var requests = [String]()
        cli.request = { method, path, body, _ in
            requests.append(method + " " + path)
            switch (method, path) {
            case ("GET", BareumStatus.path): return .response(200, gateData)
            case ("GET", "/api/status"): return reply
            case ("POST", "/api/displays"):
                XCTAssertEqual(body, Data(#"{"width":800,"height":600,"hiDPI":true}"#.utf8))
                return .response(200, Data("{}".utf8))
            case ("DELETE", "/api/displays/fixture"): return .response(200, nil)
            case ("POST", "/api/direct"):
                let text = body.map { String(decoding: $0, as: UTF8.self) }
                XCTAssertTrue([#"{"enabled":true,"port":5000}"#, #"{"enabled":false}"#, #"{"rotateToken":true}"#].contains(text ?? ""))
                let enabled = text != #"{"enabled":false}"#
                return .response(200, Data(#"{"enabled":\#(enabled),"port":5000,"urls":["http://192.0.2.10:5000/t/A3K9M7"]}"#.utf8))
            default: XCTFail(path); return .notRunning
            }
        }
        cli.stopHost = { true }
        let cases: [([String], Int32, String)] = [
            (["stop"], 0, "Stopped Bareum Remote."),
            (["display"], 1, "Error: Usage: bareum-remote display add --width W --height H [--hidpi] | remove"),
            (["display", "add", "--width", "800", "--height", "600", "--hidpi"], 0, "Display:  800x600 (800x600 px)"),
            (["display", "remove"], 0, "Display:  removed"),
            (["direct"], 1, "Error: Usage: bareum-remote direct on [--port N] | off | rotate-token"),
            (["direct", "on", "--port", "5000"], 0, "Direct:   enabled (port 5000)"),
            (["direct", "off"], 0, "Direct:   disabled (port 5000)"),
            (["direct", "rotate-token"], 0, "Direct:   enabled (port 5000)"),
            (["wake", "--help"], 0, "Usage: bareum-remote wake <peer|mac> [--broadcast <ip>]"),
            (["wake", "--broadcast"], 1, "Error: Missing IPv4 address after --broadcast."),
            (["wake", "--unknown"], 1, "Error: Unknown flag: --unknown")
        ]
        for (args, code, line) in cases {
            output = []
            errors = []
            XCTAssertEqual(cli.execute(args), code, "\(args)")
            XCTAssertEqual((code == 0 ? output : errors).first, line)
            if args == ["direct", "rotate-token"] {
                XCTAssertEqual(output.dropFirst().first, "URLs:")
                XCTAssertEqual(output.last, "  - http://192.0.2.10:5000/t/" + sample)
            }
        }
        XCTAssertEqual(requests, ["POST /api/displays", "GET /api/status", "DELETE /api/displays/fixture",
                                  "POST /api/direct", "GET " + BareumStatus.path,
                                  "POST /api/direct", "GET " + BareumStatus.path,
                                  "POST /api/direct", "GET " + BareumStatus.path])
    }

    func testOfflineDirectSavesSettingsWithoutPrintingCode() throws {
        try prepare()
        cli.isRunning = { false }
        cli.request = { _, _, _, _ in .notRunning }
        cli.loadDirect = { [sample] in DirectNetworkConfig(enabled: true, token: sample) }
        var saved: DirectNetworkConfig?
        cli.saveDirect = { saved = $0 }
        XCTAssertEqual(cli.execute(["direct", "on", "--port", "5000"]), 0)
        XCTAssertEqual(saved, DirectNetworkConfig(enabled: true, port: 5000, token: sample))
        XCTAssertEqual(output.first, "Direct:   enabled (port 5000; starts on next `bareum-remote start`)")
        XCTAssertFalse((output + errors).joined().contains(sample))
    }

    func testAllSharingCommandsFailClosedForBlockedUnreadableAndUnavailableGates() throws {
        try prepare()
        let reply = details
        let lanReply = try JSONSerialization.data(withJSONObject: ["enabled": true, "urls": [lan + "/t/" + sample]])
        let cases: [(BareumStatus?, String)] = [
            (BareumStatus(server: .listening, remoteBlocked: true), "blocked"),
            (BareumStatus(server: .listening, remoteBlocked: false, needsReview: true), "read settings"),
            (BareumStatus(server: .starting, remoteBlocked: false), "not ready"),
            (nil, "verify remote access")
        ]
        for (state, reason) in cases {
            let gateData = try state.map { try JSONEncoder().encode($0) }
            cli.request = { _, path, _, _ in
                if path == BareumStatus.path { return .response(200, gateData ?? Data("{}".utf8)) }
                if path == "/api/direct" { return .response(200, lanReply) }
                return reply
            }
            for args in [["status"], ["start"], ["url"], ["direct", "on"], ["direct", "rotate-token"]] {
                output = []
                errors = []
                XCTAssertEqual(cli.execute(args), args == ["url"] ? 1 : 0)
                let text = (output + errors).joined()
                XCTAssertTrue(text.contains(reason))
                XCTAssertFalse(text.contains(address) || text.contains(lan) || text.contains(sample))
                XCTAssertFalse(text.contains("Status:   Ready"))
                if args == ["status"] {
                    let peers = try XCTUnwrap(output.firstIndex(of: "Peers:    none"))
                    XCTAssertTrue(output.dropFirst(peers + 1).first?.hasPrefix("TailRemote:") == true || state == nil)
                    let login = try XCTUnwrap(output.firstIndex(of: "Launch at Login: on"))
                    XCTAssertEqual(output.dropFirst(login + 1).first, "\nAction required:")
                }
            }
        }
    }

    func testFirstStartCheckStillAcceptsEmptyURL() throws {
        try prepare(url: "")
        XCTAssertEqual(cli.execute(["start"]), 0)
        XCTAssertEqual(paths, ["/api/status", BareumStatus.path])
    }

    func testOpenGateWithTailnetDisabledHidesOnlyTheTailnetURL() throws {
        try prepare()
        gate.tailnetEnabled = false
        XCTAssertEqual(cli.execute(["url"]), 1)
        XCTAssertEqual(errors, ["Error: Tailscale HTTPS URL is not ready yet."])
        XCTAssertTrue(output.isEmpty)
        for command in ["status", "start"] {
            output = []
            XCTAssertEqual(cli.execute([command]), 0)
            XCTAssertTrue(output.contains("URL:      (unavailable)"))
            XCTAssertTrue(output.contains("  - " + lan + "/t/" + sample))
            XCTAssertFalse(output.joined().contains(address))
        }
    }

    func testRunningStatusShowsLoginApprovalInsteadOfOff() throws {
        try prepare(login: false)
        cli.bareum.loginStatus = { .requiresApproval }
        XCTAssertEqual(cli.execute(["status"]), 0)
        XCTAssertTrue(output.contains("Launch at Login: requires approval"))
        XCTAssertFalse(output.contains("Launch at Login: off"))
    }

    func testOfflineStatusShowsApprovalAndFiltersStartupErrors() throws {
        try prepare()
        details = .notRunning
        cli.bareum.loginStatus = { .requiresApproval }
        cli.startupError = { [sample] in "Failed " + sample.lowercased() }
        XCTAssertEqual(cli.execute(["status"]), 1)
        XCTAssertEqual(errors.prefix(3), ["Status:   Not running", "Peers:    none", "Launch at Login: requires approval"])
        cli.launchWait = .zero
        XCTAssertEqual(cli.execute(["start"]), 1)
        XCTAssertFalse(errors.joined().uppercased().contains(sample))
    }

    func testKnownCodesAreRedactedWithoutDroppingErrorDetails() {
        XCTAssertEqual(BareumCLI.publicError("Failure abcdef123456", code: "ABCDEF123456"), "Failure [redacted]")
        XCTAssertEqual(BareumCLI.publicError("Failure a3k-9m7", code: sample), "Failure [redacted]")
        XCTAssertEqual(BareumCLI.publicError("Failure /t/aoL KM7", code: "A01KM7"), "Failure /t/[redacted]")
        XCTAssertEqual(BareumCLI.publicError("Port in use", code: sample), "Port in use")
    }

    func testDirectAndDisplayErrorsPreserveDetailsAndRedactCodes() throws {
        try prepare()
        let status = details
        let gateData = try JSONEncoder().encode(gate)
        let cases = [
            ("Port in use on server", "Port in use on server"),
            ("Failure (" + sample.lowercased() + ")", "Failure ([redacted])"),
            ("Failure " + lan + "/t/legacy-example?token=another-example&retry=1",
             "Failure " + lan + "/t/[redacted]?token=[redacted]&retry=1")
        ]
        for (message, expected) in cases {
            let body = try JSONSerialization.data(withJSONObject: ["error": message])
            cli.request = { _, path, _, _ in
                if path == BareumStatus.path { return .response(200, gateData) }
                if path == "/api/status" { return status }
                return .response(400, body)
            }
            for args in [["direct", "on"], ["display", "add"], ["display", "remove"]] {
                errors = []
                XCTAssertEqual(cli.execute(args), 1)
                XCTAssertEqual(errors, ["Error: " + expected])
            }
        }
    }

    func testCommandOutputStaysAt240() throws {
        XCTAssertFalse(TailRemoteCLI.shouldHandle(["bareum-remote", "--version"]))
        for running in [true, false] {
            for installed in [true, false] {
                try prepare()
                errors.removeAll()
                output.removeAll()
                let missing = TSAccess.AccessError.notInstalled.localizedDescription
                let old = "Connect Tailscale to continue."
                var body: [String: Any] = ["localSettings": true, "screenRecording": true, "accessibility": true,
                                            "displays": [["name": "Panel", "hdr": true]],
                                            "sessions": [["networkPath": "peer-relay", "bareumRelay": "icn"]]]
                if installed { body["url"] = address } else { body["networkError"] = missing }
                cli.discoverPeers = { ([], installed ? nil : missing) }
                details = running ? .response(200, try JSONSerialization.data(withJSONObject: body)) : .notRunning
                cli.isRunning = { running }
                XCTAssertEqual(cli.execute(["status"]), running ? 0 : 1)
                let lines = running ? output : errors
                XCTAssertTrue(lines.contains(installed ? "Peers:    none" : "Peers:    unavailable (" + old + ")"))
                XCTAssertFalse(lines.contains { $0.contains("HDR") || $0.contains("peer-relay") || $0.contains(missing) })
                if running {
                    XCTAssertTrue(lines.contains("  - relay:icn"))
                    XCTAssertTrue(lines.contains("  - Panel"))
                    XCTAssertEqual(cli.execute(["url"]), installed ? 0 : 1)
                    if !installed { XCTAssertEqual(errors, ["Error: " + old]) }
                }
            }
        }
    }

    func testStatusAndURLKeepErrorDetailsWithoutAKnownCode() throws {
        try prepare()
        let body: [String: Any] = ["localSettings": true, "networkError": "Port in use",
                                   "displayError": "Failed with ABCDEF", "lastSessionError": "Session stopped"]
        details = .response(200, try JSONSerialization.data(withJSONObject: body))
        cli.discoverPeers = { ([], "Could not read peers") }
        XCTAssertEqual(cli.execute(["url"]), 1)
        XCTAssertEqual(errors, ["Error: Port in use"])
        XCTAssertEqual(cli.execute(["status"]), 0)
        XCTAssertTrue(output.contains("  - Port in use"))
        XCTAssertTrue(output.contains("LastError: Session stopped"))
        XCTAssertTrue(output.contains("DisplayErr: Failed with [redacted]"))
        XCTAssertTrue(output.contains("Peers:    unavailable (Could not read peers)"))
    }

    func testOfflineDirectOffAndUnreadableSettings() throws {
        try prepare()
        cli.isRunning = { false }
        cli.request = { _, _, _, _ in .notRunning }
        cli.loadDirect = { [sample] in DirectNetworkConfig(enabled: true, token: sample) }
        cli.saveDirect = { XCTAssertFalse($0.enabled) }
        XCTAssertEqual(cli.execute(["direct", "off"]), 0)
        XCTAssertEqual(output, ["Direct:   disabled (port 7454)"])
        cli.loadDirect = { throw BareumAccessError.needsReview }
        cli.saveDirect = { _ in XCTFail() }
        XCTAssertEqual(cli.execute(["direct", "on"]), 1)
        XCTAssertTrue(errors.joined().contains("read settings"))
    }

    func testOnlyUninstallCommandsAreHiddenAndUpdateExplainsMissingURL() throws {
        try prepare()
        let commandPaths = BareumCLICommand.paths
        XCTAssertEqual(commandPaths.count, Set(commandPaths).count)
        XCTAssertEqual(Set(commandPaths), Set([
            ["start"], ["stop"], ["url"], ["status"], ["update"], ["display"], ["display", "add"],
            ["display", "remove"], ["direct"], ["direct", "on"], ["direct", "off"], ["direct", "rotate-token"],
            ["wake"], ["help"], ["--help"], ["-h"], ["unpublish"], ["login-off"]
        ]))
        for name in ["help", "--help", "-h"] {
            XCTAssertTrue(TailRemoteCLI.shouldHandle(["bareum-remote", name]))
            XCTAssertEqual(cli.execute([name]), 0)
            let help = try XCTUnwrap(output.last)
            for hidden in ["code", "login-on", "login-off", "unpublish"] {
                XCTAssertFalse(help.contains("bareum-remote " + hidden))
            }
        }
        for removed in ["login-on", "code"] { XCTAssertFalse(TailRemoteCLI.shouldHandle(["bareum-remote", removed])) }
        for internalName in ["login-off", "unpublish"] { XCTAssertTrue(TailRemoteCLI.shouldHandle(["bareum-remote", internalName])) }
        XCTAssertEqual(cli.execute(["update"]), 1)
        XCTAssertEqual(errors.last, "Error: Updates are unavailable because this build has no update URL.")
        XCTAssertTrue(paths.isEmpty)
    }

    func testCLIHasOneTerminalWriter() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TailRemote")
        let expressions = try NSRegularExpression(pattern: #"\b(?:print|puts|fputs|fputc|printf|fprintf)\(|FileHandle\.standard(?:Output|Error)"#)
        for name in ["CLI.swift", "Bareum/BareumPresentation.swift", "Bareum/BareumCLICommand.swift", "Bareum/BareumCLI.swift"] {
            let code = try String(contentsOf: source.appendingPathComponent(name), encoding: .utf8)
            let lines = code.split(separator: "\n").filter {
                !expressions.matches(in: String($0), range: NSRange(location: 0, length: $0.utf16.count)).isEmpty
            }
            XCTAssertEqual(lines.count, name == "CLI.swift" ? 1 : 0, name)
            if name == "CLI.swift" { XCTAssertTrue(lines.first?.contains("var emit:") == true) }
        }
    }

    func testStartupErrorMustBelongToThisAppLaunch() {
        let date = Date()
        let failure = BareumHostFailure(pid: 123, launchedAt: date, message: "Fixture error")
        XCTAssertEqual(failure.message(forPID: 123, launchDate: date), "Fixture error")
        XCTAssertNil(failure.message(forPID: 456, launchDate: date))
        XCTAssertNil(failure.message(forPID: 123, launchDate: date.addingTimeInterval(1)))
    }
}
