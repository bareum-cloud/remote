#pragma once
#include "CapturePolicy.h"
#include <string>

namespace tv {
enum class CaptureResult { Timeout, Frame, Recreate, DesktopSwitch, Error };

namespace bareum {
enum class Input { Unknown, Default, Secure, Window };

struct Observation {
    uint64_t now;
    Input input;
    bool mismatch;
};

struct CaptureDecision {
    Observation seen;
    CaptureResult raw;
    CaptureResult action;
};

template<class Sync>
bool verifiedSecure(const Sync& sync) {
    return sync.attachedToInput && sync.isSecure && !sync.mismatch;
}

template<class Sync>
Input inputKind(const Sync& sync) {
    if (!sync.attachedToInput && !sync.mismatch) return Input::Unknown;
    return sync.isSecure ? Input::Secure : Input::Default;
}

enum class OpenMode { Normal, SecureGdi, Retry };

template<class Sync>
OpenMode openMode(bool window, bool forceGdi, const Sync& sync) {
    if (window || !forceGdi || (sync.attachedToInput && !sync.isSecure)) return OpenMode::Normal;
    return verifiedSecure(sync) ? OpenMode::SecureGdi : OpenMode::Retry;
}

constexpr bool useHdr(bool requested, bool secureGdi) {
    return requested && !secureGdi;
}

constexpr int retryDelay(CaptureResult action, bool usingGdi) {
    return action == CaptureResult::Recreate && usingGdi ? 150 : 0;
}

constexpr bool dxgiCursorOnly(bool received, int64_t presentTime) {
    return received && presentTime == 0;
}

// DXGI_MODE_ROTATION 값이다. 출력 재조회 뒤에도 새 값을 쓴다.
constexpr bool rotated(unsigned rotation) {
    return rotation >= 2 && rotation <= 4;
}

template<class Output, class Desc>
long rotationStatus(Output* output, Desc& desc, long unsupported) {
    const long hr = output->GetDesc(&desc);
    return hr < 0 || !rotated(desc.Rotation) ? hr : unsupported;
}

template<class Rect>
bool boundsChanged(bool found, const Rect& old, const Rect& current) {
    return !found || old.left != current.left || old.top != current.top ||
           old.right != current.right || old.bottom != current.bottom;
}

// 영상 작업이 소유한다. 캡처 스레드는 앞 스레드가 끝난 뒤에만 이 상태를 쓴다.
struct SecureCapture {
    uint64_t deadline = 0;
    bool secure = false;
    bool gdi = false;
    bool awaitingEncode = false;

    bool observe(Input input) {
        if (input == Input::Window) return false;
        if (input == Input::Default) *this = {};
        if (input == Input::Secure) secure = true;
        return secure;
    }

    bool selectGdi(uint64_t now, int& errors) {
        if (gdi || !deadline || now < deadline) return false;
        gdi = true;
        deadline = now + kSecureDesktopGraceMs;
        errors = 0;
        return true;
    }

    bool open(uint64_t now, Input input, int& errors) {
        awaitingEncode = false;
        if (!observe(input)) return false;
        deadline = startDeadlineOnce(deadline, now, kSecureDesktopGraceMs);
        selectGdi(now, errors);
        return gdi;
    }

    CaptureDecision openFailed(Observation seen, int& errors, std::string& error) {
        const auto raw = CaptureResult::Error;
        return {seen, raw, result(seen.now, seen.input, raw, false, false, errors, error)};
    }

    // 캡처 직후에만 시계를 읽고, 원래 작업 루프의 재생성 또는 오류 경로로 보낸다.
    template<class Desktop, class Observe>
    CaptureDecision capture(Desktop& desktop, unsigned waitMs, bool cursor, int& errors,
                            std::string& error, Observe sample) {
        const auto raw = desktop.captureFrame(waitMs, cursor, &error);
        const auto seen = sample(raw);
        const auto action = result(seen.now, seen.input, seen.mismatch ? CaptureResult::DesktopSwitch : raw,
                                   desktop.receivedFrame(), desktop.usingSecureGdi(), errors, error, desktop.cursorOnly());
        return {seen, raw, action};
    }

    void encoded() {
        if (!awaitingEncode) return;
        awaitingEncode = false;
        deadline = 0;
    }

    CaptureResult result(uint64_t now, Input input, CaptureResult captured,
                         bool received, bool usingGdi, int& errors, std::string& error,
                         bool cursorOnly = false) {
        using enum CaptureResult;
        if (input == Input::Unknown && usingGdi) secure = true;
        if (!observe(input)) return captured;
        if (usingGdi && !gdi) {
            gdi = true;
            errors = 0;
            deadline = now + kSecureDesktopGraceMs;
        }
        if (captured == Frame && !cursorOnly) {
            awaitingEncode = true;
            return captured;
        }
        const bool frameRetained = received && (captured == Timeout || captured == Frame);
        if (!frameRetained) {
            awaitingEncode = false;
            deadline = startDeadlineOnce(deadline, now, kSecureDesktopGraceMs);
        }
        // 보관한 그림은 기한이 지나도 다음 인코딩에서 쓸 수 있다.
        if (awaitingEncode) return captured;
        const bool reopen = selectGdi(now, errors);
        if (captured == DesktopSwitch) return DesktopSwitch;
        if (reopen) return Recreate;
        if (gdi && deadline && now >= deadline) {
            if (error.empty()) error = "Secure GDI capture produced no frame in 2 seconds";
            return Error;
        }
        return captured;
    }
};
} // namespace bareum
} // namespace tv
