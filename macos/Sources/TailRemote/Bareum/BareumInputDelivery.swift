import CoreGraphics
import Foundation

extension PlatformInputSession {
    // 메인에서 순서를 정한다. 전환만 앞선 입력이 끝날 때까지 기다린다.
    @MainActor
    func bareumDeliver(_ data: Data, closed: () -> Bool,
                       caps: (@MainActor () -> Bool)? = nil,
                       hangul: (() -> Void)? = nil,
                       finished: @escaping @Sendable () -> Void = {}) {
        var queued = false
        defer { if !queued { finished() } }
        guard !stopped, !closed() else { return }
        var local = false
        if let first = data.first, first == 5 || first == 6,
           case let .key(down, _, repeated, code) = BinaryInputFrame.decode(data),
           code == "CapsLock" || code == "HangulMode" {
            if code == "HangulMode", !down || repeated { return }
            Self.perform {}
            guard !stopped, !closed() else { return }
            if code == "HangulMode" {
                if let hangul { hangul() } else { toggleKoreanInputSource() }
                return
            }
            let forwarded = Self.perform {
                !stopped && data.withUnsafeBytes { bareumForward($0, frame: nil) }
            }
            guard !forwarded, !stopped, !closed() else { return }
            if bareumKeys.handle(code, down: down, repeatKey: repeated, change: {
                guard !stopped, caps?() ?? InputSourceSwitcher.capsLockPressed(canSwitchNow: { !self.stopped }) else { return false }
                Self.bareumCapsChanged()
                return true
            }) { return }
            local = true
        }
        queued = true
        Self.enqueue { [self, local] in
            defer { finished() }
            guard !stopped else { return }
            if local { handleDirect(data) } else { handle(data) }
        }
    }
}

// 대기 한도를 넘겨도 실제로 누를 수 있는 키와 단추의 해제는 순서대로 보낸다.
enum BareumInputRelease: Hashable {
    case key(CGKeyCode), button(UInt8), pen, magnify

    init?(_ bytes: UnsafeRawBufferPointer) {
        guard let tag = bytes.first, tag == 3 || tag == 6 || tag == 8 || tag == 9,
              let frame = BinaryInputFrame.decode(bytes) else { return nil }
        switch frame {
        case .key(false, _, _, let code):
            guard let key = PlatformInputSession.keyCodes[code] else { return nil }
            self = .key(key)
        case .mouseButton(false, _, let button, _, _, _) where button <= 4:
            self = .button(button)
        case .pen(let pen) where pen.phase == .up:
            self = .pen
        case .magnify(2, _, _, _, _):
            self = .magnify
        default: return nil
        }
    }
}
