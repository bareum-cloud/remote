import Darwin
import Foundation

// 우리 Serve 게시를 지우는 곳은 여기 하나다. 창의 테일넷 끄기, 종료, 제거 명령이 함께 쓴다.
enum BareumServeRoute {
    enum State { case absent, ours, other, unknown }
    enum Removal: Equatable {
        case removed, absent, other, failed

        // 우리 게시가 남아 있지 않다고 확인한 경우만 참이다.
        var isGone: Bool { self != .failed }

        func message(korean: Bool) -> String {
            switch self {
            case .removed: return korean ? "테일넷 게시를 지웠습니다." : "Removed the Serve route."
            case .absent: return korean ? "지울 테일넷 게시가 없습니다." : "No Serve route to remove."
            case .other: return korean ? "포트 \(BareumIdentity.remotePort)는 다른 프로그램의 게시라 그대로 두었습니다."
                                       : "Port \(BareumIdentity.remotePort) serves a different target and was left unchanged."
            case .failed: return korean
                ? "테일넷 게시가 지워졌는지 확인하지 못했습니다. Tailscale을 켜고 다시 시도하세요."
                : "Could not confirm removal of the Serve route. Start Tailscale and try again."
            }
        }
    }

    typealias Runner = (_ executable: String, _ arguments: [String]) -> Data?

    static func state(from data: Data) -> State {
        if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null" { return .absent }
        guard let config = try? JSONObject.decode(data) else { return .unknown }
        let web = config["Web"] as? [String: Any] ?? [:]
        let tcp = (config["TCP"] as? [String: Any])?[String(BareumIdentity.remotePort)]
        let entries = web.filter { $0.key.hasSuffix(":\(BareumIdentity.remotePort)") }
        if entries.isEmpty && tcp == nil { return .absent }
        let https = (tcp as? [String: Any]).flatMap { JSONObject.bool($0, "HTTPS") } == true
        let own = !entries.isEmpty && entries.values.allSatisfy {
            TSAccess.isOwnServeWebEntry($0, localPort: BareumIdentity.localPort)
        }
        return https && own ? .ours : .other
    }

    static func remove(candidates: [String] = TSAccess.defaultCandidatePaths,
                       run: Runner = { BareumServeProcess.read($0, arguments: $1) }) -> Removal {
        let present = candidates.filter { path in
            var info = stat()
            return lstat(path, &info) == 0 || (errno != ENOENT && errno != ENOTDIR)
        }
        if present.isEmpty { return .absent }
        guard let tailscale = present.first(where: {
            FileManager.default.isExecutableFile(atPath: $0) && TSAccess.isTrustedExecutable(at: $0)
        }) else { return .failed }
        func read() -> State { run(tailscale, ["serve", "status", "--json"]).map(state) ?? .unknown }
        switch read() {
        case .absent: return .absent
        case .other: return .other
        case .unknown: return .failed
        case .ours: break
        }
        // 명령의 종료값이 아니라 다시 읽은 설정으로 판단한다.
        _ = run(tailscale, ["serve", "--https=\(BareumIdentity.remotePort)", "off"])
        return read() == .absent ? .removed : .failed
    }

    // 명령 셋이 한 기한을 나눠 쓴다. 기한에 걸린 명령은 끝내고 다음 명령은 시작하지 않는다.
    static func remove(until deadline: ContinuousClock.Instant,
                       candidates: [String] = TSAccess.defaultCandidatePaths,
                       read: (String, [String], Duration) -> Data? = { BareumServeProcess.read($0, arguments: $1, timeout: $2) }) -> Removal {
        remove(candidates: candidates) { executable, arguments in
            let left = deadline - ContinuousClock.now
            guard left > .zero else { return nil }
            return read(executable, arguments, min(left, .seconds(3)))
        }
    }

    static func command(running: Bool, remove: () -> Removal, emit: (String) -> Void) -> Int32 {
        guard !running else {
            emit("Quit \(BareumIdentity.productName) first. A running host publishes the route again.")
            return 1
        }
        let result = remove()
        emit(result.message(korean: false))
        return result.isGone ? 0 : 1
    }
}
