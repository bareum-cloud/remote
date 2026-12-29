#pragma once
#include "Desktop.h"
#include "DesktopSync.h"

namespace tv::bareum {

inline bool prepareOpen(const Display& display, bool& secureGdi, bool& hdr, std::string* error) {
    details = {};
    details.rotation = display.rotation;
    if (!secureGdi) return true;
    const auto sync = checkThreadInputDesktop();
    const auto mode = openMode(display.window != nullptr, secureGdi, sync);
    if (mode == OpenMode::Retry)
        return setHrError(HRESULT_FROM_WIN32(sync.lastError ? sync.lastError : ERROR_BUSY),
                          "Verify secure desktop", error);
    secureGdi = mode == OpenMode::SecureGdi;
    hdr = useHdr(hdr, secureGdi);
    return true;
}

inline HRESULT checkRotation(IDXGIOutput1* output) {
    DXGI_OUTPUT_DESC desc{};
    const auto hr = rotationStatus(output, desc, DXGI_ERROR_UNSUPPORTED);
    details.rotation = desc.Rotation;
    return hr;
}

inline bool monitorChanged(HMONITOR monitor, const RECT& bounds) {
    MONITORINFO info{sizeof(info)};
    const bool found = monitor && GetMonitorInfoW(monitor, &info);
    recordSize(info.rcMonitor.right - info.rcMonitor.left, info.rcMonitor.bottom - info.rcMonitor.top);
    return boundsChanged(found, bounds, info.rcMonitor);
}

} // namespace tv::bareum
