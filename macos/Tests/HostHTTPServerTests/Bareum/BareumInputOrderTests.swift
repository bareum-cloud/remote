import AppKit
import XCTest
@testable import TailRemote

@MainActor
final class BareumInputOrderTests: XCTestCase {
    private func key(_ code: String, down: Bool = true, repeated: Bool = false) -> Data {
        Data([down ? 5 : 6, 0, repeated ? 1 : 0, UInt8(code.utf8.count)] + code.utf8)
    }

    private let pen = Data([9, 1] + Array(repeating: UInt8(0), count: 18))
    private let click = Data([2, 0, 0, 1, 0, 1, 0, 1, 0, 0, 0])

    func testStopDiscardsQueuedEventsAndReleasesOnlyPostedKeys() {
        var events: [CGEventType] = []
        let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) { events.append($0.type) }
        input.isSecureEventInputEnabled = { false }
        input.handle(key("KeyA"))
        let resume = DispatchSemaphore(value: 0)
        PlatformInputSession.enqueue { _ = resume.wait(timeout: .now() + 3) }
        for data in [key("KeyB"), pen, click] {
            XCTAssertNotNil(BinaryInputFrame.decode(data))
            PlatformInputSession.enqueue { input.handle(data) }
        }
        input.stop()
        XCTAssertTrue(input.stopped)
        resume.signal()
        PlatformInputSession.perform {}
        XCTAssertEqual(events, [.keyDown, .keyUp])
    }

    func testMainOrderAndSecureForwarding() {
        var calls: [String] = []
        let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) { calls.append($0.type == .keyDown ? "key" : "click") }
        input.isSecureEventInputEnabled = { false }
        for data in [key("KeyA"), key("CapsLock"), key("CapsLock", down: false), key("KeyB"),
                     key("HangulMode"), key("HangulMode", repeated: true), key("HangulMode", down: false),
                     key("KeyC"), click] {
            input.bareumDeliver(data, closed: { false }, caps: { calls.append("caps"); return true },
                                hangul: { calls.append("hangul") })
        }
        PlatformInputSession.perform {}
        XCTAssertEqual(calls, ["key", "caps", "key", "hangul", "key", "click"])
        input.isSecureEventInputEnabled = { true }
        input.forwardPrivilegedInput = { _, _, _, _ in calls.append("daemon"); return true }
        input.releasePrivilegedInput = { _ in calls.append("release") }
        input.bareumDeliver(key("CapsLock"), closed: { false }, caps: { XCTFail(); return true })
        XCTAssertEqual(calls.last, "daemon")
        input.stop()
        PlatformInputSession.perform {}
        XCTAssertEqual(calls.last, "release")
    }

    func testCloseWhileWaitingAndBeforeDelivery() async {
        for code in ["CapsLock", "HangulMode"] {
            let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) { _ in XCTFail() }
            var probes = 0
            input.bareumDeliver(key(code), closed: { probes += 1; return probes > 1 },
                                caps: { XCTFail(); return true }, hangul: { XCTFail() })
            XCTAssertEqual(probes, 2)
            await withCheckedContinuation { done in
                DispatchQueue.main.async {
                    input.bareumDeliver(self.key(code), closed: { false },
                                        caps: { XCTFail(); return true }, hangul: { XCTFail() })
                    done.resume()
                }
                input.stop()
            }
            PlatformInputSession.perform {}
        }
    }

    func testCapsFailureFallsThroughAndStopCancelsFocus() async throws {
        var events = 0
        let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) { _ in events += 1 }
        input.isSecureEventInputEnabled = { false }
        for down in [true, false] {
            input.bareumDeliver(key("CapsLock", down: down), closed: { false }, caps: { false })
        }
        PlatformInputSession.perform {}
        XCTAssertEqual(events, 2)
        input.onTextFocus = { _ in XCTFail() }
        var up = click
        up[0] = 3
        input.handle(up)
        input.stop()
        PlatformInputSession.perform {}
        try await Task.sleep(for: .milliseconds(100))
    }

    func testShortcutFallbackRunsWhenStillPending() async throws {
        let selected = Locked<[String]>([])
        let input = PlatformInputSession(bounds: .zero) { _ in }
        input.bareumSimulateLayout(count: 2, shortcut: true) { selected.value.append($0) }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(selected.value, ["ko"])
    }

    func testDelayedHangulCannotUndoCapsOrStop() async throws {
        for (count, shortcut) in [(2, true), (2, false), (3, true), (3, false)] {
            for stop in [true, false] {
                let changes = Locked<[String]>([])
                let input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) { _ in changes.value.append("shortcut") }
                input.isSecureEventInputEnabled = { false }
                input.bareumDeliver(key("HangulMode"), closed: { false }, hangul: {
                    input.bareumSimulateLayout(count: count, shortcut: shortcut) { changes.value.append($0) }
                })
                XCTAssertEqual(changes.value, count == 2 && shortcut ? ["shortcut", "shortcut"] : ["ko"])
                if stop { input.stop() } else {
                    input.bareumDeliver(key("CapsLock"), closed: { false }, caps: { changes.value.append("caps"); return true })
                }
                let expected = changes.value
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(changes.value, expected)
            }
        }
    }
}
