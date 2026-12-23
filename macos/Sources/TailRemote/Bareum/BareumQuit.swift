import AppKit
import Darwin
import os

// 게시 명령과 종료할 때의 제거가 겹치지 않게 한다. 종료가 시작되면 새 게시를 받지 않는다.
final class BareumServeTurn: @unchecked Sendable {
    static let shared = BareumServeTurn()
    private let condition = NSCondition()
    private var publishing = 0
    private var ended = false

    func publish<T>(_ body: () throws -> T) throws -> T {
        try condition.withLock {
            guard !ended else { throw CancellationError() }
            publishing += 1
        }
        defer {
            condition.withLock {
                publishing -= 1
                condition.broadcast()
            }
        }
        return try body()
    }

    // 진행 중인 게시가 기한 안에 끝났으면 참이다.
    func end(until deadline: ContinuousClock.Instant) -> Bool {
        condition.withLock {
            ended = true
            while publishing > 0 {
                let left = (deadline - ContinuousClock.now).bareumSeconds
                guard left > 0 else { return false }
                _ = condition.wait(until: Date(timeIntervalSinceNow: left))
            }
            return true
        }
    }
}

extension Duration {
    var bareumSeconds: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

// 종료할 때 게시를 지우는 동안 주 스레드를 기한까지만 막는다. 주 실행 루프에 기대지 않으므로 종료를 부른 자리와 상관없이 끝난다.
enum BareumQuit {
    static let limit: Duration = .seconds(4)
    static let grace: Duration = .milliseconds(500)
    static var lockURL: URL { lockURL(beside: SettingsStore.defaultURL) }

    static func lockURL(beside settings: URL) -> URL {
        settings.deletingLastPathComponent().appendingPathComponent("quit.lock")
    }

    static func withdraw(turn: BareumServeTurn, lock: URL, limit: Duration = limit,
                         remove: @escaping @Sendable (ContinuousClock.Instant) -> BareumServeRoute.Removal) -> BareumServeRoute.Removal {
        // 잠금은 닫지 않는다. 프로세스가 끝날 때 풀려야 다시 켠 앱이 포트와 게시를 이어받을 수 있다.
        if hold(lock) == nil { NSLog("Bareum Remote: quit lock unavailable") }
        let deadline = ContinuousClock.now + limit
        let result = OSAllocatedUnfairLock(initialState: BareumServeRoute.Removal.failed)
        let done = DispatchSemaphore(value: 0)
        let worker = Thread {
            let removal = turn.end(until: deadline) ? remove(deadline) : .failed
            result.withLock { $0 = removal }
            done.signal()
        }
        worker.qualityOfService = .userInitiated
        worker.start()
        // 명령은 기한에 스스로 끝난다. 그 밖의 확인이 멈춘 경우까지 여기서 끊는다.
        guard done.wait(timeout: .now() + (limit + grace).bareumSeconds) == .success else { return .failed }
        return result.withLock { $0 }
    }

    static func hold(_ url: URL) -> Int32? {
        let file = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return nil }
        for _ in 0..<10 {
            if flock(file, LOCK_EX | LOCK_NB) == 0 { return file }
            usleep(10_000)
        }
        close(file)
        return nil
    }

    private static func isHeld(_ url: URL) -> Bool {
        let file = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard file >= 0 else { return false }
        defer { close(file) }
        return flock(file, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    static func waits(_ arguments: [String]) -> Bool {
        guard TailRemoteCLI.shouldHandle(arguments) else { return true }
        return [BareumCLICommand.start, .unpublish].map(\.rawValue).contains(arguments[1])
    }

    // 끝나는 중인 앱을 실행 중으로 잘못 보거나, 그 앱이 새 게시를 지우지 않게 한다.
    static func waitForPrevious(_ arguments: [String], lock: URL = lockURL, limit: Duration = .seconds(6),
                                others: () -> Bool = isAnotherRunning) {
        guard waits(arguments), isHeld(lock) else { return }
        let deadline = ContinuousClock.now + limit
        while isHeld(lock) && ContinuousClock.now < deadline { usleep(50_000) }
        // 실행 중인 앱의 목록은 프로세스가 끝난 뒤 조금 늦게 바뀐다.
        let listed = ContinuousClock.now + .seconds(1)
        while others() && ContinuousClock.now < listed {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
            usleep(20_000)
        }
    }

    static func isAnotherRunning() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: BareumIdentity.bundleIdentifier)
            .contains { !$0.isTerminated && $0.processIdentifier != getpid() }
    }

    @discardableResult
    static func waitForExit(_ processes: [pid_t], limit: Duration = .seconds(6)) -> Bool {
        let deadline = ContinuousClock.now + limit
        func running() -> Bool { processes.contains { $0 > 0 && (kill($0, 0) == 0 || errno == EPERM) } }
        while running() {
            guard ContinuousClock.now < deadline else { return false }
            usleep(50_000)
        }
        return true
    }
}
