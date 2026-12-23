import Foundation
import Security

// 강화 런타임이 없으면 같은 사용자의 다른 프로그램이 우리 실행 파일에 라이브러리를 끼울 수 있다.
// 그러면 서명 요구만으로는 잠금 화면 입력을 보내는 쪽을 믿을 수 없다.
enum BareumCodeSignature {
    enum Problem: LocalizedError, Equatable {
        case unreadable, adHoc, noRuntime, entitlements, debugged

        private var reason: (String, String) {
            switch self {
            case .unreadable: return ("서명을 읽지 못했습니다.", "The signature could not be read.")
            case .adHoc: return ("인증서 없이 서명한 개발용 앱입니다.", "This is an ad-hoc development build.")
            case .noRuntime: return ("강화 런타임 없이 서명한 앱입니다.", "This build has no hardened runtime.")
            case .entitlements: return ("서명에 허용하지 않은 권한이 있습니다.", "The signature has unexpected entitlements.")
            case .debugged: return ("디버거가 연결된 앱입니다.", "A debugger is attached.")
            }
        }

        func message(korean: Bool) -> String {
            korean ? reason.0 + " 원격 잠금 해제에는 인증서와 강화 런타임으로 서명한 앱이 필요합니다."
                   : reason.1 + " Remote Unlock requires a build signed with a certificate and hardened runtime."
        }
        var errorDescription: String? { message(korean: false) }
    }

    private static let adHocFlag: UInt32 = 0x2
    private static let runtimeFlag: UInt32 = 0x10000
    private static let debuggedStatus: UInt32 = 0x1000_0000

    // 우리 앱은 권한을 하나도 쓰지 않는다. 라이브러리 확인을 푸는 권한이 붙으면 강화 런타임도 소용없다.
    static func problem(flags: UInt32, status: UInt32, entitlements: [String: Any]) -> Problem? {
        if flags & runtimeFlag == 0 || status & runtimeFlag == 0 { return .noRuntime }
        if status & debuggedStatus != 0 { return .debugged }
        if !entitlements.isEmpty { return .entitlements }
        return flags & adHocFlag == 0 ? nil : .adHoc
    }

    // 파일의 서명과 커널이 실행 중인 프로세스에 적용한 상태를 함께 읽는다.
    static func problem(of code: SecCode) -> Problem? {
        let dynamic = unsafeBitCast(code, to: SecStaticCode.self)
        var raw: CFDictionary?
        let fields = SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSDynamicInformation | kSecCSRequirementInformation)
        guard SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopySigningInformation(dynamic, fields, &raw) == errSecSuccess,
              let info = raw as? [String: Any],
              let flags = info[kSecCodeInfoFlags as String] as? NSNumber,
              let status = info[kSecCodeInfoStatus as String] as? NSNumber else { return .unreadable }
        return problem(flags: flags.uint32Value, status: status.uint32Value,
                       entitlements: info[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:])
    }

    static func ownProblem() -> Problem? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return .unreadable }
        return problem(of: code)
    }

    static func registering(problem: Problem? = ownProblem(), _ register: () throws -> Void) throws {
        if let problem { throw problem }
        try register()
    }

    static func daemonAcceptsPeers(problem: Problem? = ownProblem()) -> Bool {
        guard let problem else { return true }
        NSLog("Bareum Remote daemon: refusing all clients. %@", problem.message(korean: false))
        return false
    }
}
