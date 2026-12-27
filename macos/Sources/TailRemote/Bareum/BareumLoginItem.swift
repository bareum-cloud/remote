import Foundation
import ServiceManagement

enum BareumLoginItem {
    static func turnOff(status: () -> SMAppService.Status, unregister: () throws -> Void,
                        emit: (String) -> Void) -> Int32 {
        func matches(_ state: SMAppService.Status) -> Bool {
            state == .notRegistered || state == .notFound
        }
        let before = status()
        if matches(before) {
            emit(description(false))
            return 0
        }
        var reason = ""
        do { try unregister() } catch {
            let error = error as NSError
            reason = " (\(error.domain) \(error.code))"
        }
        // 호출이 실패해도 그사이 등록 상태가 바뀔 수 있다.
        if matches(status()) {
            emit(description(false))
            return 0
        }
        let name = BareumIdentity.productName
        emit("Could not turn off Launch at Login\(reason). Check \(name) in System Settings > General > Login Items.")
        return 1
    }

    static func description(_ enabled: Bool) -> String {
        "Launch at Login: " + (enabled ? "on" : "off")
    }
}
