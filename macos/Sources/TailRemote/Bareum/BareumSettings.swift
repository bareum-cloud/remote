import Darwin
import Foundation

// 설정 파일이 없는 것과 읽지 못한 것을 구분한다. 읽지 못하면 닫힌 값과 확인 필요 표시를 돌려준다.
enum BareumSettings {
    private static let direct = "directNetwork"
    private static let key = "bareumCookieKey"
    private static let generation = "bareumGeneration"
    private static let openTailnet = "bareumOpenTailnet"
    private static let tailnetOff = "bareumTailnetOff"
    private static let review = "bareumNeedsReview"

    static func read(_ url: URL) -> [String: Any] {
        load(url) ?? [direct: DirectNetworkConfig(enabled: false).dictionary, review: true]
    }

    private static func load(_ url: URL) -> [String: Any]? {
        var info = stat()
        if lstat(url.path, &info) != 0 && errno == ENOENT { return [:] }
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // 접속 설정을 쓴 적이 있으면 LAN 값도 함께 있어야 한다.
        let written = [direct, key, generation, openTailnet, tailnetOff, review].contains { root[$0] != nil }
        let lan = (root[direct] as? [String: Any]).flatMap { JSONObject.bool($0, "enabled") }
        return written && lan == nil ? nil : root
    }

    // 덮어쓰기 전에 같은 파일을 가리키는 이름을 하나 더 만든다. 그사이 파일이 없는 순간이 생기지 않는다.
    static func preserveUnreadable(_ url: URL, now: Date = Date()) throws {
        guard needsReview(read(url)) else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = url.path + ".unreadable-" + formatter.string(from: now)
        for number in 0..<100 {
            if link(url.path, number == 0 ? base : "\(base)-\(number)") == 0 { return }
            guard errno == EEXIST else { break }
        }
        throw PlatformError("Could not keep a copy of the unreadable settings.", status: 500)
    }

    static func needsReview(_ root: [String: Any]) -> Bool { root[review] as? Bool == true }

    static func requireWritable(_ url: URL) throws {
        if needsReview(read(url)) { throw BareumAccessError.needsReview }
    }

    static func credentials(in root: [String: Any]) -> BareumCredentials {
        guard let raw = root[key] as? String, let data = Data(base64Encoded: raw), data.count == 32,
              let number = JSONObject.int(root, generation), number > 0 else { return .fresh() }
        return BareumCredentials(code: token(in: root), key: data, generation: number,
                                 openTailnet: root[openTailnet] as? String,
                                 tailnetEnabled: JSONObject.bool(root, tailnetOff) != true)
    }

    static func write(_ value: BareumCredentials, lan: DirectNetworkConfig, to root: inout [String: Any]) {
        root[direct] = lan.dictionary
        root[key] = value.key.base64EncodedString()
        root[generation] = value.generation
        root[openTailnet] = value.openTailnet
        root[tailnetOff] = value.tailnetEnabled ? nil : true
        root[review] = nil
    }

    // 앱이 꺼져 있을 때 명령이 코드를 바꿔도 세대 번호가 함께 오른다.
    static func setDirect(_ lan: DirectNetworkConfig, in root: inout [String: Any]) {
        if let number = JSONObject.int(root, generation), !DirectNetworkConfig.constantTimeEqual(token(in: root), lan.token) {
            root[generation] = number &+ 1
        }
        root[direct] = lan.dictionary
    }

    private static func token(in root: [String: Any]) -> String {
        (root[direct] as? [String: Any])?["token"] as? String ?? ""
    }
}
