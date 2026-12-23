import XCTest
@testable import TailRemote

final class BareumCLITests: XCTestCase {
    @MainActor
    func testCommandTableHasNoRemoteAvailabilityOutput() throws {
        let cases: [[String]: Int32] = [
            ["start"]: 0, ["stop"]: 0, ["url"]: 1, ["status"]: 0, ["update"]: 1,
            ["display"]: 1, ["display", "add"]: 0, ["display", "remove"]: 0,
            ["direct"]: 1, ["direct", "on"]: 1, ["direct", "off"]: 0, ["direct", "rotate-token"]: 0,
            ["unpublish"]: 0, ["login-off"]: 0, ["wake"]: 1, ["help"]: 0, ["--help"]: 0, ["-h"]: 0,
        ]
        let paths = BareumCLICommand.paths
        XCTAssertEqual(Set(paths), Set(cases.keys), "명령표의 모든 갈래에 시험이 필요합니다.")
        XCTAssertEqual(paths.count, Set(paths).count)

        let presence = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .absent)
        let listening = BareumStatus(server: .listening, original: presence)
        let status = try JSONEncoder().encode(listening)
        let oldStatus = Data(#"{"url":"https://host.example","displays":[{"id":"fixture","isVirtual":true}]}"#.utf8)
        let enabledLAN = Data(#"{"enabled":true,"port":7454,"urls":["http://192.0.2.10:7454/"]}"#.utf8)
        let disabledLAN = Data(#"{"enabled":false}"#.utf8)

        for running in [true, false] {
            for path in paths {
                let expected = try XCTUnwrap(cases[path], "새 명령 경로: \(path)")
                XCTAssertTrue(TailRemoteCLI.shouldHandle(["bareum-remote"] + path))
                var cli = TailRemoteCLI()
                var output = [String]()
                var directBody: Data?
                var saved: DirectNetworkConfig?
                var launches = 0
                cli.isRunning = { running || launches > 0 }
                cli.startupError = { nil }
                cli.read = { BareumStatus(original: presence) }
                cli.launch = { launches += 1; return 0 }
                cli.launchWait = .zero
                cli.stopHost = { running }
                cli.unpublish = { XCTAssertFalse(running); return .removed }
                cli.loginOff = { emit in BareumLoginItem.turnOff(status: { .notRegistered }, unregister: { XCTFail() }, emit: emit) }
                cli.loadDirect = { DirectNetworkConfig(enabled: true, port: 7454, token: "") }
                cli.saveDirect = { saved = $0 }
                cli.emit = { line, _ in output.append(line) }
                cli.request = { method, route, body, _ in
                    switch (method, route) {
                    case ("GET", BareumStatus.path): return .response(200, status)
                    case ("GET", "/api/status"): return .response(200, oldStatus)
                    case ("POST", "/api/displays"), ("DELETE", "/api/displays/fixture"):
                        return .response(200, Data("{}".utf8))
                    case ("POST", "/api/direct"):
                        directBody = body
                        return running ? .response(200, path.last == "off" ? disabledLAN : enabledLAN) : .notRunning
                    default:
                        XCTFail("예상하지 않은 요청: \(method) \(route)")
                        return .notRunning
                    }
                }
                let code = cli.execute(path)
                XCTAssertEqual(code, (!running && path == ["status"]) || (running && path == ["unpublish"]) ? 1 : (!running && path == ["direct","on"] ? 0 : expected), "\(path), 실행 중: \(running)")
                XCTAssertEqual(launches, !running && path == ["start"] ? 1 : 0)
                XCTAssertFalse(output.isEmpty, "\(path)")
                let message = output.joined(separator: "\n")
                XCTAssertNil(message.range(of: #"준비됨|활성|\b(?:ready|active|enabled|connecting)\b|\bURLs?:|https?://"#,
                                           options: [.regularExpression, .caseInsensitive]), "\(path)")
                if path == ["direct", "rotate-token"] {
                    XCTAssertEqual(directBody.map { String(decoding: $0, as: UTF8.self) }, #"{"rotateToken":true}"#)
                    XCTAssertTrue(message.contains("LAN setting is on."))
                    if !running { XCTAssertEqual(saved?.enabled, true) }
                }
                if ["--help", "-h", "help"].contains(path[0]) {
                    XCTAssertTrue(message.contains("quit it from its own menu"))
                }
            }
        }
    }

    @MainActor
    func testStartAndStatusFailAndShowServerErrorWhenAppCannotReply() {
        for command in ["start", "status"] {
            for failure in [nil, "Fixture port unavailable"] {
                var cli = TailRemoteCLI()
                var output = [String]()
                cli.isRunning = { true }
                cli.startupError = { failure }
                cli.read = { XCTFail("실행 중인 앱은 직접 조회하지 않습니다."); return BareumStatus() }
                cli.launch = { XCTFail("실행 중인 앱을 다시 열지 않습니다."); return 1 }
                cli.request = { _, _, _, _ in .notRunning }
                cli.emit = { line, _ in output.append(line) }
                XCTAssertNotEqual(cli.execute([command]), 0)
                let message = output.joined(separator: "\n")
                if let failure {
                    XCTAssertTrue(message.hasPrefix("Server error: \(failure)\nRemote blocked"))
                } else {
                    XCTAssertTrue(message.contains("Could not read status from the running host."))
                    XCTAssertTrue(message.contains("Remote blocked"))
                }
            }
        }
    }

    @MainActor
    func testNewLaunchWithoutAnAnswerFails() {
        var cli = TailRemoteCLI()
        var launched = false
        var output = [String]()
        cli.isRunning = { launched }
        cli.startupError = { nil }
        cli.launch = { launched = true; return 0 }
        cli.launchWait = .zero
        cli.request = { _, _, _, _ in .response(200, Data()) }
        cli.emit = { line, _ in output.append(line) }
        XCTAssertNotEqual(cli.execute(["start", "--headless"]), 0)
        XCTAssertTrue(launched)
        XCTAssertTrue(output.joined().contains("Could not read status from the running host."))
    }

    func testCLIHasOneTerminalWriter() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TailRemote")
        let expressions = try NSRegularExpression(pattern: #"\b(?:print|puts|fputs|fputc|printf|fprintf)\(|FileHandle\.standard(?:Output|Error)"#)
        for name in ["CLI.swift", "Bareum/BareumPresentation.swift", "Bareum/BareumCLICommand.swift"] {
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
