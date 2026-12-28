import Foundation
import os

// 서버가 실제로 확보한 포트를 앱의 화면과 메뉴에서도 읽는다.
final class BareumLANListener: Sendable {
    private let boundPort = OSAllocatedUnfairLock<UInt16?>(initialState: nil)

    var port: UInt16? { boundPort.withLock { $0 } }

    func setPort(_ port: UInt16?) {
        boundPort.withLock { $0 = port }
    }
}

extension HostController {
    var bareumTailnetError: String? { bareumTailnetCheckError ?? networkError }

    var bareumTailnetURL: URL? {
        guard bareumTailnetError == nil, let access, access.online else { return nil }
        return access.url
    }

    func resetBareumTailnetCheck() {
        bareumTailnetRevision &+= 1
        bareumTailnetCheckError = nil
    }

    func recordDirectError(_ error: Error?, portChange: Bool = false) {
        bareumPortChangeFailed = error != nil && portChange
        directError = error?.localizedDescription
    }
}
