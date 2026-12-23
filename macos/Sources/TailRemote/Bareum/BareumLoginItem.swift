import Foundation
import ServiceManagement

// 로그인 시 실행은 SMAppService.mainApp 으로 등록된다. 이 앱의 실행 파일만 자기 등록을 풀 수 있다.
enum BareumLoginItem {
    static func turnOff(status: () -> SMAppService.Status = { SMAppService.mainApp.status },
                        unregister: () throws -> Void = { try SMAppService.mainApp.unregister() },
                        emit: (String) -> Void) -> Int32 {
        func registered() -> Bool { [.enabled, .requiresApproval].contains(status()) }
        guard registered() else {
            emit("Launch at Login is not registered.")
            return 0
        }
        var reason = ""
        do { try unregister() } catch {
            let error = error as NSError
            reason = " (\(error.domain) \(error.code))"
        }
        // 호출의 결과가 아니라 다시 읽은 등록 상태로 판단한다.
        guard registered() else {
            emit("Turned off Launch at Login.")
            return 0
        }
        emit("Could not turn off Launch at Login\(reason). Remove \(BareumIdentity.productName) in System Settings > General > Login Items.")
        return 1
    }
}
