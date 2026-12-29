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

    private func text(_ string: String) -> Data {
        let n = string.utf8.count
        return Data([7, UInt8(truncatingIfNeeded: n), UInt8(n >> 8)] + string.utf8)
    }

    func testStopInsideTextCompletesOnlyFirstPair() {
        for prefix in ["a", "가"] {
            var events: [CGEventType] = []
            var input: PlatformInputSession!
            input = PlatformInputSession(bounds: .zero) { event in
                events.append(event.type)
                if events.count == 1 { input.stop() }
            }
            input.handleDirect(text(prefix + String(repeating: "가b", count: 510)))
            PlatformInputSession.perform {}
            XCTAssertEqual(events.count, 2)
            XCTAssertEqual(Array(events.prefix(2)), [.keyDown, .keyUp])
            input = nil
        }
    }

    func testStopInsideSecureTextStopsForwarding() {
        var input: PlatformInputSession!
        input = PlatformInputSession(bounds: .zero) { _ in XCTFail() }
        input.isSecureEventInputEnabled = { true }
        var sent: [Data] = []
        input.forwardPrivilegedInput = { _, _, data, _ in
            sent.append(data)
            input.stop()
            return true
        }
        var released = 0
        input.releasePrivilegedInput = { _ in released += 1 }
        input.handle(text("가bc"))
        PlatformInputSession.perform {}
        XCTAssertEqual(sent, [text("가")])
        XCTAssertEqual(released, 1)
        input = nil
    }

    func testStopBeforeRepeatDoesNotSendAgain() {
        var events: [CGEventType] = []
        let input = PlatformInputSession(bounds: .zero) { events.append($0.type) }
        input.handleDirect(key("KeyA"))
        input.isSecureEventInputEnabled = { [weak input] in input?.stop(); return false }
        input.handle(key("KeyA", repeated: true))
        PlatformInputSession.perform {}
        XCTAssertEqual(events, [.keyDown, .keyUp])
    }

    func testSecureTextFallbackContinuesFromFirstUnsentCharacter() {
        var local: [CGEventType] = []
        let input = PlatformInputSession(bounds: .zero) { local.append($0.type) }
        input.isSecureEventInputEnabled = { true }
        var sent: [Data] = []
        input.forwardPrivilegedInput = { _, _, data, _ in
            sent.append(data)
            return sent.count == 1
        }
        var releases = 0
        input.releasePrivilegedInput = { _ in releases += 1 }
        input.handle(text("가bc"))
        XCTAssertEqual(sent, [text("가"), text("b")])
        XCTAssertEqual(local, [.keyDown, .keyUp, .keyDown, .keyUp])
        XCTAssertEqual(releases, 1)
    }

    func testStopDuringShortcutStillReleasesKey() {
        var events: [CGEventType] = []
        var input: PlatformInputSession!
        input = PlatformInputSession(bounds: .zero) { event in
            events.append(event.type)
            input.stop()
        }
        input.bareumSimulateLayout(count: 2, shortcut: true) { _ in XCTFail() }
        PlatformInputSession.perform {}
        XCTAssertEqual(events, [.keyDown, .keyUp])
        input = nil
    }

    func testStopDuringPenTransitionOnlyFinishesReleases() {
        var eraser = pen
        eraser[1] |= 8
        let wheel = Data([4, 0, 0, 0, 0, 0, 0, 0, 0, 128, 63, 0, 0, 0, 0])
        for next in [pen, eraser, click, wheel, Data([1] + Array(repeating: 0, count: 9)),
                     Data([8, 0, 1] + Array(repeating: 0, count: 8))] {
            var events: [CGEventType] = []
            var input: PlatformInputSession!
            let cutoff = next == pen ? 1 : 3
            input = PlatformInputSession(bounds: CGRect(x: 0, y: 0, width: 800, height: 600)) { event in
                events.append(event.type)
                if events.count == cutoff { input.stop() }
            }
            if next.first == 1 {
                var hover = pen
                hover[1] = 0
                input.handleDirect(hover)
            } else if next != pen { input.handleDirect(pen) }
            input.handleDirect(next)
            PlatformInputSession.perform {}
            XCTAssertTrue(input.stopped)
            let expected: [CGEventType]
            if next == pen { expected = [.tabletProximity, .tabletProximity] }
            else if next.first == 1 { expected = [.tabletProximity, .mouseMoved, .tabletProximity] }
            else { expected = [.tabletProximity, .leftMouseDown, .leftMouseUp, .tabletProximity] }
            XCTAssertEqual(events, expected)
            input = nil
        }
    }

    func testPasteWithClosedSessionFailsBeforeResolvingFiles() async throws {
        let req = HostRequest(method: "POST", path: "/api/clipboard",
            body: Data(#"{"paste":true,"files":[],"x":0.5,"y":0.5,"sessionID":"ended"}"#.utf8),
            local: false, direct: true, directToken: nil, clientIP: "192.0.2.1", hostHeader: nil)
        do {
            _ = try await HostController().handleClipboardPost(req)
            XCTFail()
        } catch let error as PlatformError {
            XCTAssertEqual(error.status, 404)
        }
    }

    func testRevokedPasteReleasesOnlyPressedKeys() async {
        for cutoff in 0...2 {
            let current = Locked(cutoff > 0)
            var events: [CGEventType] = []
            let pasted = await BareumAdmission.$isCurrent.withValue(.init { current.value }) {
                await DropTargetProbe.postCommandVPasteEvents(
                    makeKeyEvent: { CGEvent(keyboardEventSource: nil, virtualKey: $0, keyDown: $1) },
                    post: { event in
                        events.append(event.type)
                        if events.count == cutoff { current.value = false }
                    }, keyHoldMs: 0)
            }
            XCTAssertEqual(pasted, cutoff == 2)
            XCTAssertEqual(events, cutoff == 0 ? [] : cutoff == 1 ? [.flagsChanged, .flagsChanged] :
                [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
        }
    }

    func testSessionStopAfterCommandCancelsPaste() async {
        let input = PlatformInputSession(bounds: .zero) { _ in XCTFail() }
        var events: [CGEventType] = []
        let pasted = await BareumAdmission.$pasteInputs.withValue([input]) {
            await DropTargetProbe.postCommandVPasteEvents(
                makeKeyEvent: { CGEvent(keyboardEventSource: nil, virtualKey: $0, keyDown: $1) },
                post: { event in
                    events.append(event.type)
                    input.stop()
                }, keyHoldMs: 0)
        }
        PlatformInputSession.perform {}
        XCTAssertFalse(pasted)
        XCTAssertEqual(events, [.flagsChanged, .flagsChanged])
    }

    func testRevokedClickDoesNotActivateOrPaste() async {
        let current = Locked(true)
        let pasted = await BareumAdmission.$isCurrent.withValue(.init { current.value }) {
            await DropTargetProbe.performPasteWithActivationCheck(
                targetPID: 1, activate: { _ in XCTFail() },
                postClick: { current.value = false; return true }, frontmostPID: { 2 },
                postPasteShortcut: { XCTFail(); return true }, timeoutSeconds: 0, initialSettleMs: 0)
        }
        XCTAssertFalse(pasted)
    }

    func testRevokedDragFinishesOnlyMouseUp() async {
        let current = Locked(true)
        var events: [CGEventType] = []
        let geometry = NativeFileDrag.computeDragGeometry(normX: 0.5, normY: 0.5,
            displayBounds: CGRect(x: 0, y: 0, width: 800, height: 600), primaryDisplayHeight: 600)
        let result = await BareumAdmission.$isCurrent.withValue(.init { current.value }) {
            await NativeFileDrag.runEventSequence(geometry: geometry, postMouseEvent: { type, _, _ in
                events.append(type)
                if type == .leftMouseDown { current.value = false }
                return true
            }, waitForSessionStart: { true }, waitForSessionEnd: { .copy },
            stepDelayMs: 0, settleBeforeDownMs: 0, hoverBeforeUpMs: 0)
        }
        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(events, [.mouseMoved, .leftMouseDown, .leftMouseUp])
    }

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

    func testFullQueueKeepsReleasesInOrderAndBoundsDuplicates() throws {
        let session = try TailRTCSession(useSystemAudioCapture: false)
        defer { session.close() }
        var events: [CGEventType] = []
        let input = PlatformInputSession(bounds: .zero) { events.append($0.type) }
        func reserve(_ data: Data) -> Bool {
            data.withUnsafeBytes { session.reserveInboundDCBudget(bytes: $0.count, input: $0) }
        }
        let down = key("KeyA")
        let up = key("KeyA", down: false)
        XCTAssertTrue(reserve(down))
        input.handleDirect(down)
        for _ in 1..<256 { XCTAssertTrue(reserve(click)) }
        XCTAssertFalse(reserve(key("KeyA", repeated: true)))
        XCTAssertFalse(reserve(Data([1] + Array(repeating: 0, count: 9))))
        XCTAssertFalse(reserve(Data([6])))
        XCTAssertFalse(reserve(key("Unknown", down: false)))
        if reserve(up) { input.handleDirect(up) }
        XCTAssertEqual(events, [.keyDown, .keyUp])
        XCTAssertFalse(reserve(up))
        var mouseUp = click
        mouseUp[0] = 3
        var penUp = pen
        penUp[1] = 3
        for release in [mouseUp, penUp, Data([8, 2] + Array(repeating: 0, count: 9))] {
            XCTAssertTrue(reserve(release))
            XCTAssertFalse(reserve(release))
        }
        session.stateLock.withLock { $0.pendingInboundDCItems = 0; $0.pendingInboundDCBytes = 0 }
        XCTAssertTrue(reserve(down))
        session.stateLock.withLock { $0.pendingInboundDCBytes = 4 * 1024 * 1024 }
        XCTAssertFalse(reserve(down))
        XCTAssertTrue(reserve(up))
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
