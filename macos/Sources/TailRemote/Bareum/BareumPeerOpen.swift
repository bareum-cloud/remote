import AppKit

enum BareumPeerOpen {
    enum Destination: String, CaseIterable {
        case viewer, browser

        func title(korean: Bool) -> String {
            switch self {
            case .viewer: return korean ? "Bareum Remote Viewer로 열기" : "Open in Bareum Remote Viewer"
            case .browser: return korean ? "브라우저로 열기" : "Open in Browser"
            }
        }
    }

    private static let key = "BareumPeerDestination"
    static func destination(in defaults: UserDefaults = .standard) -> Destination {
        Destination(rawValue: defaults.string(forKey: key) ?? "") ?? .viewer
    }

    static func select(_ destination: Destination, in defaults: UserDefaults = .standard) {
        defaults.set(destination.rawValue, forKey: key)
    }

    // 원래 URL 전체를 대조한다. 디코딩한 호스트나 포트만 보면 빈 질의와 이스케이프가 사라진다.
    static func request(for url: URL) -> URL? {
        guard let host = url.host, let port = url.port,
              url.absoluteString == "https://\(host):\(port)",
              [BareumIdentity.remotePort, BareumIdentity.originalRemotePort].contains(port),
              host.utf8.count <= 253, host.lowercased().hasSuffix(".ts.net") else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 4, labels.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }) else { return nil }
        return URL(string: "bareum-remote-viewer://connect?address=\(host):\(port)")
    }

    @MainActor
    static func open(_ url: URL, destination: Destination = destination(),
                     locate: () -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "cloud.bareum.remote") },
                     browser: @escaping @MainActor () -> Void,
                     completion: @escaping @MainActor ((opened: Bool, focusedExisting: Bool)) -> Void) {
        guard destination == .viewer, let request = request(for: url), let viewer = locate() else {
            browser()
            return
        }
        NSWorkspace.shared.open([request], withApplicationAt: viewer, configuration: .init()) { app, error in
            DispatchQueue.main.async {
                if app != nil && error == nil { completion((true, false)) }
                else { browser() }
            }
        }
    }
}
