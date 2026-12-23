import Foundation

enum BareumWebTranslations {
    static func response(to request: HTTPRequest, webRoot: URL) async -> HostResponse? {
        let prefix = "/i18n/"
        guard request.path.hasPrefix(prefix) else { return nil }
        guard request.method == "GET" || request.method == "HEAD" else {
            return .error("Method not supported.", status: 405)
        }
        let filename = request.path.dropFirst(prefix.count)
        let suffix = ".json"
        guard filename.hasSuffix(suffix) else { return .error("Not found.", status: 404) }
        let name = filename.dropLast(suffix.count)
        guard !name.isEmpty, name.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || $0 == 45
        }) else { return .error("Not found.", status: 404) }

        let asset = webRoot.appendingPathComponent("i18n", isDirectory: true).appendingPathComponent(String(filename))
        guard let data = try? await HTTPFileIO.run({ try Data(contentsOf: asset) }) else {
            return .error("Not found.", status: 404)
        }
        return HostResponse(status: 200, type: "application/json; charset=utf-8", body: data)
    }
}
