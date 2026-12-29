#pragma once
#include <windows.h>

namespace tv::bareum {

// 복제 재시도가 성공해도 직전 프레임 획득 오류는 별도로 남긴다.
struct CaptureDetails {
    unsigned rotation = 0;
    unsigned width = 0, height = 0;
    HRESULT duplicate = S_OK, acquire = S_OK, failure = S_OK;
    bool hdrChanged = false;
};
inline thread_local CaptureDetails details;

inline void recordFailure(HRESULT hr) { details.failure = hr; }
inline HRESULT duplicationResult(HRESULT hr) {
    details.duplicate = hr;
    return hr;
}
inline void recordAcquire(HRESULT hr) { details.acquire = hr; }
inline void recordHdrChange() { details.hdrChanged = true; }
inline void recordSize(unsigned w, unsigned h) {
    details.width = w;
    details.height = h;
}

} // namespace tv::bareum
