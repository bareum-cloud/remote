import Foundation

extension PlatformInputSession {
    // 메인에서 순서를 정한다. 전환만 앞선 입력이 끝날 때까지 기다린다.
    @MainActor
    func bareumDeliver(_ data: Data, closed: () -> Bool,
                       caps: @MainActor () -> Bool = { InputSourceSwitcher.capsLockPressed() },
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
                guard caps() else { return false }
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
