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
}
