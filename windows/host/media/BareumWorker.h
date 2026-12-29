#pragma once
#include "BareumDiagnostics.h"

namespace tv::bareum {

class CaptureWorker {
    int& errors;
    SecureCapture policy;
    Diagnostics diagnostics;

    static Observation observe(const Display& display) {
        if (display.window) return {GetTickCount64(), Input::Window, false};
        const auto sync = checkThreadInputDesktop();
        return {GetTickCount64(), inputKind(sync), sync.mismatch};
    }

public:
    explicit CaptureWorker(int& count) : errors(count) {}

    void beforeRespawn(const Display& display) {
        const auto seen = observe(display);
        policy.open(seen.now, seen.input, errors);
    }

    std::unique_ptr<Desktop> open(const Display& display, std::string* error, int w, int h, bool hdr) {
        const auto seen = observe(display);
        const bool gdi = policy.open(seen.now, seen.input, errors);
        return Desktop::create(display, error, w, h, hdr, gdi);
    }

    bool openFailed(const Display& display, std::string& error, bool& recreate) {
        const auto mode = policy.gdi ? "open_gdi" : "open";
        const auto decision = policy.openFailed(observe(display), errors, error);
        diagnostics.record(display, mode, decision);
        recreate = decision.action == CaptureResult::Recreate;
        return !recreate;
    }

    CaptureResult capture(const Display& display, Desktop& desktop, unsigned wait, bool cursor,
                          std::string& error) {
        details.hdrChanged = false;
        details.failure = S_OK;
        details.acquire = S_OK;
        const auto decision = policy.capture(desktop, wait, cursor, errors, error,
                                             [&](CaptureResult) { return observe(display); });
        diagnostics.record(display, desktop.captureMode(), decision);
        return decision.action;
    }

    void encoded(bool changed, const Desktop& desktop) {
        policy.encoded(changed, desktop.cursorOnly());
    }

    void encoderError() { diagnostics.encoderError(); }
};

} // namespace tv::bareum
