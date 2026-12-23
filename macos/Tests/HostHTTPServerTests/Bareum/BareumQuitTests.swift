import Darwin
import os
import ServiceManagement
import XCTest
@testable import TailRemote

// 설정 파일을 가진 모의 tailscale 이다. 원본의 7443 게시를 늘 함께 두고 7453 만 넣고 뺀다.
struct BareumMockTailscale {
    enum Hang: String { case none, status, off }

    static let original = #""host.example:7443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:17581"}}}"#
    static let without = #"{"TCP":{"7443":{"HTTPS":true}},"Web":{\#(original)}}"#
    static func with(_ target: String = "http://127.0.0.1:17591") -> String {
        #"{"TCP":{"7443":{"HTTPS":true},"7453":{"HTTPS":true}},"Web":{\#(original),"host.example:7453":{"Handlers":{"/":{"Proxy":"\#(target)"}}}}}"#
    }

    let dir: URL
    var path: String { dir.appendingPathComponent("tailscale").path }

    init(_ dir: URL, route: String?, hang: Hang = .none) throws {
        self.dir = dir
        try Data((route.map { Self.with($0) } ?? Self.without).utf8).write(to: dir.appendingPathComponent("serve.json"))
        try Data(Self.with().utf8).write(to: dir.appendingPathComponent("with.json"))
        try Data(Self.without.utf8).write(to: dir.appendingPathComponent("without.json"))
        try Data().write(to: dir.appendingPathComponent("log"))
        try Data(#"{"BackendState":"Running","TUN":true,"Self":{"ID":"s","DNSName":"host.example.","OS":"macOS","Online":true,"TailscaleIPs":["192.0.2.1"]},"CertDomains":["host.example"]}"#.utf8)
            .write(to: dir.appendingPathComponent("status.json"))
        try Data("""
        #!/bin/sh
        cd "\(dir.path)" || exit 8
        printf '%s\\n' "$*" >> log
        case "$*" in
          "status --json") cat status.json ;;
          "serve status --json") \(hang == .status ? "echo $$ > pid; exec sleep 20" : "cat serve.json") ;;
          "serve --https=7453 off") \(hang == .off ? "echo $$ > pid; sleep 1; " : "")cp without.json serve.json ;;
          "serve --bg --https=7453 http://127.0.0.1:17591") cp with.json serve.json ;;
          *) exit 9 ;;
        esac
        """.utf8).write(to: URL(fileURLWithPath: path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }

    private func text(_ name: String) throws -> String {
        try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
    }
    func log() throws -> [String] { try text("log").split(separator: "\n").map(String.init) }
    func config() throws -> String { try text("serve.json") }
    func hungProcess() throws -> pid_t {
        try XCTUnwrap(pid_t(try text("pid").trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}

final class BareumQuitTests: XCTestCase {
    private var dir: URL!
    private var lock: URL { dir.appendingPathComponent("quit.lock") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    private func withdraw(_ candidates: [String], turn: BareumServeTurn = BareumServeTurn(),
                          limit: Duration = .seconds(4)) -> BareumServeRoute.Removal {
        BareumQuit.withdraw(turn: turn, lock: lock, limit: limit) { BareumServeRoute.remove(until: $0, candidates: candidates) }
    }

    func testQuitRemovesOnlyOurRoute() throws {
        let ours = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591")
        XCTAssertEqual(withdraw([ours.path]), .removed)
        XCTAssertEqual(try ours.config(), BareumMockTailscale.without, "원본의 7443 은 그대로다")
    }

    func testQuitLeavesOtherTargetsAndMissingTailscaleAlone() throws {
        for target in ["http://127.0.0.1:17581", "http://127.0.0.1:9000", "http://192.0.2.4:17591"] {
            let other = try BareumMockTailscale(dir, route: target)
            XCTAssertEqual(withdraw([other.path]), .other)
            XCTAssertEqual(try other.log(), ["serve status --json"])
            XCTAssertEqual(try other.config(), BareumMockTailscale.with(target))
        }
        XCTAssertEqual(withdraw([dir.appendingPathComponent("none").path]), .absent)
    }

    func testTailscaleThatDoesNotAnswerCannotHoldTheQuit() throws {
        let mock = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591", hang: .status)
        let started = ContinuousClock.now
        XCTAssertEqual(withdraw([mock.path], limit: .milliseconds(600)), .failed)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertEqual(try mock.log(), ["serve status --json"])
        XCTAssertEqual(kill(try mock.hungProcess(), 0), -1, "시간이 지난 명령을 남기지 않는다")
    }

    // 끄기 명령이 늦으면 함께 끝낸다. 남겨 두면 다시 켠 앱의 게시를 나중에 지운다.
    func testLateOffCommandNeverLandsAfterTheQuit() throws {
        let mock = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591", hang: .off)
        XCTAssertEqual(withdraw([mock.path], limit: .milliseconds(600)), .failed)
        XCTAssertEqual(kill(try mock.hungProcess(), 0), -1)
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertEqual(try mock.config(), BareumMockTailscale.with())
    }

    // 확인하다가 시간이 다 되면 끄기 명령은 시작하지도 않는다.
    func testNoCommandStartsAfterTheDeadline() throws {
        let mock = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591")
        var started = [[String]]()
        let result = BareumServeRoute.remove(until: ContinuousClock.now + .milliseconds(100), candidates: [mock.path]) { _, arguments, _ in
            started.append(arguments)
            Thread.sleep(forTimeInterval: 0.2)
            return Data(BareumMockTailscale.with().utf8)
        }
        XCTAssertEqual(result, .failed)
        XCTAssertEqual(started, [["serve", "status", "--json"]])
    }

    func testRemovalThatIgnoresTheDeadlineStillReturns() {
        let started = ContinuousClock.now
        let result = BareumQuit.withdraw(turn: BareumServeTurn(), lock: lock, limit: .milliseconds(200)) { _ in
            Thread.sleep(forTimeInterval: 3)
            return .removed
        }
        XCTAssertEqual(result, .failed)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
    }

    // 게시 명령이 도는 중에 종료하면 그 명령이 끝난 뒤에 지운다.
    func testRemovalFollowsThePublicationInProgress() throws {
        let mock = try BareumMockTailscale(dir, route: nil)
        let turn = BareumServeTurn()
        let entered = DispatchSemaphore(value: 0)
        let (path, folder) = (mock.path, dir!)
        Thread.detachNewThread {
            try? turn.publish {
                entered.signal()
                Thread.sleep(forTimeInterval: 0.4)
                _ = BareumServeProcess.read(path, arguments: ["serve", "--bg", "--https=7453", "http://127.0.0.1:17591"])
                try Data().write(to: folder.appendingPathComponent("published"))
            }
        }
        entered.wait()
        XCTAssertEqual(withdraw([mock.path], turn: turn), .removed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("published").path))
        XCTAssertEqual(try mock.config(), BareumMockTailscale.without)

        // 뒤늦게 이어진 확인은 다시 게시하지 못한다.
        XCTAssertThrowsError(try TSAccess.configure(cli: mock.path, turn: turn)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try mock.config(), BareumMockTailscale.without)
    }

    func testPublicationThatNeverEndsCannotHoldTheQuit() {
        let turn = BareumServeTurn()
        let entered = DispatchSemaphore(value: 0)
        let finish = DispatchSemaphore(value: 0)
        Thread.detachNewThread { try? turn.publish { entered.signal(); finish.wait() } }
        entered.wait()
        let result = BareumQuit.withdraw(turn: turn, lock: lock, limit: .milliseconds(300)) { _ in
            XCTFail("게시가 끝나기 전에는 지우지 않는다")
            return .removed
        }
        XCTAssertEqual(result, .failed)
        finish.signal()
    }

    // 충돌이나 강제 종료로 남은 게시는 그대로 이어 쓰고, 지워졌으면 같은 게시를 다시 만든다.
    func testNextLaunchTakesOverALeftRouteAndRestoresARemovedOne() throws {
        let mock = try BareumMockTailscale(dir, route: "http://127.0.0.1:17591")
        let before = try mock.config()
        let first = try TSAccess.configure(cli: mock.path)
        XCTAssertFalse(try mock.log().contains { $0.hasPrefix("serve --bg") })
        XCTAssertEqual(withdraw([mock.path]), .removed)
        let second = try TSAccess.configure(cli: mock.path)
        XCTAssertEqual(try mock.config(), before)
        XCTAssertEqual(first.url, second.url)
    }

    // MARK: 종료하는 중에 다시 켜기

    func testNewLaunchWaitsUntilTheQuittingAppIsGone() throws {
        let held = try XCTUnwrap(BareumQuit.hold(lock))
        let released = OSAllocatedUnfairLock(initialState: false)
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.4)
            released.withLock { $0 = true }
            close(held)
        }
        var checks = 0
        BareumQuit.waitForPrevious(["app"], lock: lock, others: {
            XCTAssertTrue(released.withLock { $0 })
            checks += 1
            return checks < 3
        })
        XCTAssertTrue(released.withLock { $0 })
        XCTAssertEqual(checks, 3, "목록에서 사라질 때까지 본다")
    }

    func testQuittingAppHoldsTheLockUntilItsProcessEnds() throws {
        XCTAssertEqual(BareumQuit.withdraw(turn: BareumServeTurn(), lock: lock, limit: .seconds(1)) { _ in .removed }, .removed)
        XCTAssertNil(BareumQuit.hold(lock))
        let started = ContinuousClock.now
        BareumQuit.waitForPrevious(["app", "--headless"], lock: lock, limit: .milliseconds(300), others: { false })
        let waited = ContinuousClock.now - started
        XCTAssertGreaterThan(waited, .milliseconds(250))
        XCTAssertLessThan(waited, .seconds(2), "멈춘 앱이 새 앱을 붙잡지 않는다")
    }

    func testOnlyLaunchesAndUnpublishWait() throws {
        _ = try XCTUnwrap(BareumQuit.hold(lock))
        for arguments in [["app", "status"], ["app", "stop"], ["app", "--help"], ["app", "login-off"]] {
            let started = ContinuousClock.now
            BareumQuit.waitForPrevious(arguments, lock: lock, others: { XCTFail(); return false })
            XCTAssertLessThan(ContinuousClock.now - started, .milliseconds(200))
        }
        for arguments in [["app"], ["app", "--headless"], ["app", "start"], ["app", "unpublish"]] {
            XCTAssertTrue(BareumQuit.waits(arguments), "\(arguments)")
        }
        // 종료 중인 앱이 없으면 파일도 만들지 않고 바로 지난다.
        let none = dir.appendingPathComponent("none.lock")
        BareumQuit.waitForPrevious(["app"], lock: none, others: { XCTFail(); return false })
        XCTAssertFalse(FileManager.default.fileExists(atPath: none.path))
    }

    func testStopWaitsForTheProcessToEnd() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["0.4"]
        try process.run()
        let pid = process.processIdentifier
        XCTAssertFalse(BareumQuit.waitForExit([pid], limit: .milliseconds(100)))
        XCTAssertTrue(BareumQuit.waitForExit([pid], limit: .seconds(5)))
    }

    // MARK: 로그인 시 실행

    func testLoginItemIsUnregisteredAndReadAgain() {
        typealias Status = SMAppService.Status
        let failure = NSError(domain: "fixture", code: 7)
        let cases: [(before: Status, after: Status, error: Error?, code: Int32, calls: Int)] = [
            (.enabled, .notRegistered, nil, 0, 1),
            (.requiresApproval, .notRegistered, nil, 0, 1),
            (.enabled, .notRegistered, failure, 0, 1),
            (.enabled, .enabled, nil, 1, 1),
            (.enabled, .enabled, failure, 1, 1),
            (.notRegistered, .notRegistered, nil, 0, 0),
            (.notFound, .notFound, nil, 0, 0),
        ]
        for item in cases {
            var status = item.before
            var calls = 0
            var output = [String]()
            let code = BareumLoginItem.turnOff(status: { status }, unregister: {
                calls += 1
                status = item.after
                if let error = item.error { throw error }
            }, emit: { output.append($0) })
            XCTAssertEqual(code, item.code, "\(item)")
            XCTAssertEqual(calls, item.calls)
            XCTAssertEqual(output.count, 1)
            XCTAssertEqual(output[0].contains("System Settings"), item.code != 0)
            if item.code != 0, item.error != nil { XCTAssertTrue(output[0].contains("fixture 7")) }
        }
    }
}
