import AppKit

// 서버가 포트에 연결하지 못하면 상태 API도 답할 수 없다.
struct BareumHostFailure: Codable {
    let pid: pid_t
    let launchedAt: Date
    let message: String

    private static var url: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(BareumIdentity.bundleIdentifier + ".startup.json")
    }

    @MainActor
    static func record(_ message: String) {
        let app = NSRunningApplication.current
        guard let date = app.launchDate else { return }
        let failure = Self(pid: app.processIdentifier, launchedAt: date, message: message)
        do {
            try JSONEncoder().encode(failure).write(to: url, options: .atomic)
        } catch {
            NSLog("Bareum Remote: Could not save local server startup status.")
        }
    }

    @MainActor
    static func read(for app: NSRunningApplication) -> String? {
        guard let data = try? Data(contentsOf: url),
              let failure = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return failure.message(forPID: app.processIdentifier, launchDate: app.launchDate)
    }

    func message(forPID pid: pid_t, launchDate: Date?) -> String? {
        self.pid == pid && launchedAt == launchDate ? message : nil
    }
}
