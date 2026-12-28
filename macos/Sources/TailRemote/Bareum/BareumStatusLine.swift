import Foundation

struct BareumConnection: Equatable {
    let id: String
    let name: String
    let lane: BareumLane
    let started: Date

    @MainActor
    static func current(_ access: BareumAccess?) -> [Self] {
        guard let access else { return [] }
        return access.gate.active().map { Self(id: $0.id, name: access.title($0), lane: $0.lane, started: $0.started) }
    }

    var time: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "MM-dd HH:mm 'KST'"
        return formatter.string(from: started)
    }
}

// 주 상태, 접속자, 원본 감지는 각각 결정한다. 메뉴와 세 탭에서 같은 값을 쓴다.
struct BareumStatusLine {
    enum Tone { case red, orange, gray, amber, green, blue }
    enum Fix { case require, connect }
    enum SessionButton { case disconnect(String), showAll, count(Int) }

    let tone: Tone
    let title: String
    let detail: String
    let fix: Fix?
    let connections: [BareumConnection]
    let countTitle: String?
    let sessionButton: SessionButton?
    let original: String?
    let lanPortWarning: String?
    let korean: Bool

    var text: String { detail.isEmpty ? title : title + " · " + detail }
    var additionalLANWarning: String? { detail == lanPortWarning ? nil : lanPortWarning }

    static func portChangeError(korean: Bool) -> String {
        korean ? "포트를 바꾸지 못했습니다" : "Could not change the port"
    }
    var sessionButtonTitle: String? {
        switch sessionButton {
        case .disconnect: return korean ? "끊기" : "Disconnect"
        case .showAll: return korean ? "모두 보기" : "Show All"
        case .count(let n): return korean ? "\(n)대 접속 중" : "\(n) connected"
        case nil: return nil
        }
    }
    var fixTitle: String? {
        switch fix {
        case .require: return korean ? "코드 요구 켜기" : "Require Code"
        case .connect: return korean ? "Tailscale 연결" : "Connect to Tailscale"
        case nil: return nil
        }
    }

    init(_ status: BareumStatus, state: HubState, connections: [BareumConnection], installed: Bool) {
        self.init(status, korean: state.languageCode == "ko", connections: connections,
                  permissions: [state.screenRecording, state.accessibility].filter { !$0 }.count,
                  online: state.remoteURL != nil, error: state.networkError,
                  lan: state.bareumLANPort != nil,
                  lanFailed: state.directError != nil || (state.directEnabled && state.bareumLANPort == nil),
                  lanPortChangeFailed: state.bareumPortChangeFailed, installed: installed)
    }

    init(_ status: BareumStatus, korean ko: Bool, connections: [BareumConnection] = [],
         permissions: Int = 0, online: Bool = true, error: String? = nil,
         lan: Bool = false, lanFailed: Bool = false, lanPortChangeFailed: Bool = false, installed: Bool = true) {
        korean = ko
        let portWarning = lan && lanPortChangeFailed ? Self.portChangeError(korean: ko) : nil
        lanPortWarning = portWarning
        self.connections = connections
        let n = connections.count
        let count = ko ? "\(n)대 접속 중" : "\(n) device\(n == 1 ? "" : "s") connected"
        countTitle = n == 0 ? nil : count
        var button: SessionButton? = n == 0 ? nil : .count(n)
        if status.original.app == .present {
            original = ko ? "TailRemote가 함께 켜져 있습니다. TailRemote의 Tailscale 접속에는 코드가 없습니다."
                          : "TailRemote is also running. Its Tailscale connections do not require a code."
        } else {
            original = status.original.message(korean: ko)
        }

        let ready = ko ? "준비됨" : "Ready"
        let offline = ko ? "오프라인" : "Offline"
        let result: (Tone, String, String, Fix?)
        if status.phase == .blocked {
            result = (.red, ko ? "원격 접속 막힘" : "Remote access blocked", status.blockReason(korean: ko), nil)
        } else if status.tailnetEnabled && !status.requireCode {
            let short = ko ? "누구나 조작 가능" : "All can control"
            let full = ko ? "같은 Tailscale 네트워크의 기기 누구나 조작 가능" : "Any device on your Tailscale network can control this Mac"
            result = (.orange, ko ? "코드 없이 열려 있음" : "Open without a code", n > 0 ? short : full, .require)
        } else if status.phase == .starting {
            result = (.gray, ko ? "시작하는 중…" : "Starting…", "", nil)
        } else if permissions > 0 {
            result = (.amber, ko ? "설정 필요" : "Setup needed",
                      ko ? "macOS 권한 \(permissions)개" : "\(permissions) macOS permission\(permissions == 1 ? "" : "s")", nil)
        } else if let portWarning {
            result = (.green, ko ? "LAN / VPN으로 받는 중" : "Receiving over LAN / VPN", portWarning, nil)
        } else if !lan && lanFailed {
            result = (.amber, ko ? "LAN / VPN을 열지 못함" : "Could not start LAN / VPN", "", nil)
        } else if !lan && !status.tailnetEnabled {
            result = (.gray, ko ? "원격 접속 꺼짐" : "Remote access off",
                      ko ? "Tailscale과 LAN / VPN을 모두 꺼 두었습니다" : "Tailscale and LAN / VPN are both off", nil)
        } else if !lan && (!online || error != nil) {
            let https = error?.contains("login.tailscale.com/admin/dns") == true
            let certificate = ko ? "Tailscale HTTPS 인증서가 필요합니다" : "Tailscale HTTPS certificate required"
            result = (.amber, offline, https ? certificate : (ko ? "Tailscale에 연결되지 않음" : "Not connected to Tailscale"),
                      installed && !https ? .connect : nil)
        } else if let first = connections.first {
            let name = ko ? "\(first.name) 접속 중" : "\(first.name) connected"
            let since = ko ? "\(first.time.suffix(9))부터" : "since \(first.time.suffix(9))"
            result = (.blue, n == 1 ? name : count, n == 1 ? since : (ko ? "\(first.name) 외 \(n-1)대" : "\(first.name) + \(n-1)"), nil)
            button = n == 1 ? .disconnect(first.id) : .showAll
        } else {
            let lanOnly = !status.tailnetEnabled || !online || error != nil
            result = (.green, ready, lanOnly ? (ko ? "LAN / VPN으로만 받는 중" : "LAN / VPN only")
                                           : (ko ? "접속 코드 사용 중" : "Access code on"), nil)
        }
        (tone, title, detail, fix) = result
        sessionButton = button
    }
}
