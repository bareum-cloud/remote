import Foundation
import XCTest
@testable import TailRemote

final class BareumOriginalPresenceTests: XCTestCase {
    func testServeLookupMatchesBothPortsAndLoopbackTarget() {
        for host in ["127.0.0.1", "localhost", "[::1]"] {
            let route = #"{"Web":{"fixture.example:7443":{"Handlers":{"/":{"Proxy":"http://\#(host):17581"}}}}}"#
            XCTAssertEqual(BareumOriginalPresence.serveState(from: Data(route.utf8)), .present)
            let foreground = #"{"Foreground":{"fixture":\#(route)}}"#
            XCTAssertEqual(BareumOriginalPresence.serveState(from: Data(foreground.utf8)), .present)
        }
        let tcp = #"{"TCP":{"7443":{"TCPForward":"127.0.0.1:17581"}}}"#
        XCTAssertEqual(BareumOriginalPresence.serveState(from: Data(tcp.utf8)), .present)
        let unrelated = #"{"Web":{"fixture.example:7443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:17591"}}}}}"#
        XCTAssertEqual(BareumOriginalPresence.serveState(from: Data(unrelated.utf8)), .absent)
        XCTAssertEqual(BareumOriginalPresence.serveState(from: Data("{}".utf8)), .absent)
    }

    func testUnreadableServeStatusRemainsUnknown() {
        for raw in ["", "null", #"{"Web":true}"#, #"{"Web":{"fixture.example:7443":true}}"#,
                    #"{"TCP":{"7443":{"TCPForward":true}}}"#,
                    #"{"Foreground":{"fixture":{"Web":true}}}"#] {
            XCTAssertEqual(BareumOriginalPresence.serveState(from: Data(raw.utf8)), .unknown, raw)
        }
    }

    func testMissingSocketAndUnexpectedFileAreDifferent() throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertEqual(BareumOriginalPresence.socketState(at: fixture.path), .absent)
        try Data().write(to: fixture)
        defer { try? FileManager.default.removeItem(at: fixture) }
        XCTAssertEqual(BareumOriginalPresence.socketState(at: fixture.path), .unknown)
    }

    func testEachPresenceShowsWarningAndUnknownChecksStayVisibleInBothLanguages() throws {
        let absent = BareumOriginalPresence(app: .absent, daemon: .absent, serve: .absent)
        XCTAssertNil(absent.message(korean: true))
        XCTAssertNil(absent.message(korean: false))
        for (key, korean, english) in [
            (\BareumOriginalPresence.app, "원본 앱", "original app"),
            (\BareumOriginalPresence.daemon, "데몬 소켓", "daemon socket"),
            (\BareumOriginalPresence.serve, "Serve 항목", "Serve route")
        ] {
            var fixture = absent
            fixture[keyPath: key] = .present
            XCTAssertTrue(try XCTUnwrap(fixture.message(korean: true)).contains(korean))
            XCTAssertTrue(try XCTUnwrap(fixture.message(korean: false)).contains(english))
        }
        let mixed = BareumOriginalPresence(app: .absent, daemon: .present, serve: .unknown)
        let korean = try XCTUnwrap(mixed.message(korean: true))
        XCTAssertTrue(korean.contains("확인하지 못함: Serve 항목"))
        XCTAssertTrue(korean.contains("원본은 이 앱의 접속 코드를 묻지 않습니다"))
        let english = try XCTUnwrap(mixed.message(korean: false))
        XCTAssertTrue(english.contains("Could not verify: Serve route"))
        XCTAssertTrue(english.contains("The original does not ask for this app’s access code"))
    }

    func testMissingTailscaleIsDistinctFromAnUnusableInstallation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let candidate = folder.appendingPathComponent("tailscale")
        let missing = BareumOriginalPresence.readServe(candidates: [candidate.path])
        XCTAssertEqual(missing.0, .absent)
        XCTAssertEqual(missing.1, .tailscaleMissing)
        let presence = BareumOriginalPresence(app: .absent, daemon: .absent, serve: missing.0, serveFailure: missing.1)
        XCTAssertEqual(presence.message(korean: true), "Tailscale 없음")
        XCTAssertEqual(presence.message(korean: false), "Tailscale not installed")
        try Data().write(to: candidate)
        let unusable = BareumOriginalPresence.readServe(candidates: [candidate.path])
        XCTAssertEqual(unusable.0, .unknown)
        XCTAssertEqual(unusable.1, .tailscaleUnavailable)
    }

    func testServeQueryBoundsReadWhenWrapperLeavesAChild() throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { if FileManager.default.fileExists(atPath: marker.path) { try? FileManager.default.removeItem(at: marker) } }
        let started = ContinuousClock.now
        let data = BareumServeProcess.read("/bin/sh", arguments: [
            "-c", #"( /bin/sleep 1; /usr/bin/touch "$1" ) & exit 0"#, "fixture", marker.path
        ], timeout: .milliseconds(150))
        XCTAssertNil(data)
        XCTAssertLessThan(started.duration(to: .now), .milliseconds(800))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertEqual(BareumServeProcess.read("/bin/sh", arguments: ["-c", "printf '{}'"]), Data("{}".utf8))
    }

    func testSignatureResultIsReusedOnlyForTheSameFile() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("a".utf8).write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        var checks = 0
        func verify(_ path: String) -> Bool {
            checks += 1
            return (try? Data(contentsOf: URL(fileURLWithPath: path))) == Data("a".utf8)
        }
        XCTAssertTrue(BareumSignatureCache.validate(at: path.path, verify: verify))
        XCTAssertTrue(BareumSignatureCache.validate(at: path.path, verify: verify))
        XCTAssertEqual(checks, 1)
        try Data("b".utf8).write(to: path, options: .atomic)
        XCTAssertFalse(BareumSignatureCache.validate(at: path.path, verify: verify))
        XCTAssertFalse(BareumSignatureCache.validate(at: path.path, verify: verify))
        XCTAssertEqual(checks, 2)
    }
}
