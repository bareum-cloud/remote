#pragma once
#include "BareumDesktop.h"
#include "../ProtectedFs.h"
#include <shlobj.h>
#include <cstdio>
#include <mutex>

namespace tv::bareum {

inline std::wstring diagnosticsFolder() {
    PWSTR root = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_ProgramData, 0, nullptr, &root))) return {};
    auto folder = fs::join(root, L"TailRemote");
    CoTaskMemFree(root);
    return folder;
}

// 기록 대상은 고정된 이름 두 개다. 링크나 여러 이름을 가진 파일에는 쓰지 않는다.
inline void appendDiagnostics(const std::wstring& folder, const char* line, DWORD length) {
    static std::mutex writer;
    std::lock_guard lock(writer);
    const auto active = fs::join(folder, L"capture-diag.log");
    const auto previous = fs::join(folder, L"capture-diag.1.log");
    if (fs::isPathOrAncestorReparsePoint(active) || fs::isReparsePoint(previous) ||
        !fs::isRegularFile(fs::join(folder, L"capture-diag.on"))) return;
    for (int i = 0; i < 2; ++i) {
        HANDLE file = CreateFileW(active.c_str(), FILE_APPEND_DATA | FILE_READ_ATTRIBUTES,
                                  FILE_SHARE_READ, nullptr, OPEN_ALWAYS, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
        if (file == INVALID_HANDLE_VALUE) return;
        BY_HANDLE_FILE_INFORMATION info{};
        if (!GetFileInformationByHandle(file, &info) || info.nNumberOfLinks != 1 ||
            (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY))) {
            CloseHandle(file);
            return;
        }
        if (!info.nFileSizeHigh && info.nFileSizeLow <= 256 * 1024 - length) {
            DWORD written = 0;
            WriteFile(file, line, length, &written, nullptr);
            CloseHandle(file);
            return;
        }
        CloseHandle(file);
        if (!MoveFileExW(active.c_str(), previous.c_str(), MOVEFILE_REPLACE_EXISTING)) return;
    }
}

inline SYSTEMTIME koreaTime() {
    FILETIME file{};
    GetSystemTimeAsFileTime(&file);
    ULARGE_INTEGER ticks{};
    ticks.LowPart = file.dwLowDateTime;
    ticks.HighPart = file.dwHighDateTime;
    ticks.QuadPart += 9ULL * 3600 * 10000000;
    file = {ticks.LowPart, ticks.HighPart};
    SYSTEMTIME time{};
    FileTimeToSystemTime(&file, &time);
    return time;
}

class Diagnostics {
    std::wstring folder;
    uint64_t nextCheck = 0, nextSummary = 0;
    bool enabled = false;
    std::string last;
    unsigned counts[5]{};
    unsigned hdr = 0, encoder = 0, lost = 0;

public:
    void encoderError() { if (enabled) ++encoder; }

    void record(Observation seen, const Display& display, const char* mode, CaptureResult result) {
        if (seen.now >= nextCheck) {
            nextCheck = seen.now + 1000;
            if (folder.empty()) folder = diagnosticsFolder();
            enabled = !folder.empty() && fs::isRegularFile(fs::join(folder, L"capture-diag.on"));
            if (!enabled) {
                last.clear();
                nextSummary = 0;
                for (auto& count : counts) count = 0;
                hdr = encoder = lost = 0;
                return;
            }
        }
        if (!enabled) return;
        static constexpr const char* names[] = {"unknown", "default", "secure", "window"};
        char state[256];
        const auto& b = display.bounds;
        std::snprintf(state, sizeof(state),
            "desktop=%s mode=%s rotation=%u bounds=%ldx%ld frame=%ux%u duplicate=%08lX acquire=%08lX failure=%08lX",
            names[static_cast<unsigned>(seen.input)], mode,
            rotated(details.rotation) ? (details.rotation - 1) * 90 : 0,
            b.right - b.left, b.bottom - b.top, details.width, details.height,
            static_cast<unsigned long>(details.duplicate), static_cast<unsigned long>(details.acquire),
            static_cast<unsigned long>(details.failure));
        ++counts[static_cast<unsigned>(result)];
        hdr += details.hdrChanged;
        lost += details.acquire == DXGI_ERROR_ACCESS_LOST;
        const bool summary = seen.now >= nextSummary;
        if (summary || last != state) {
            last = state;
            const auto t = koreaTime();
            char line[512];
            const int n = std::snprintf(line, sizeof(line),
                "%04u-%02u-%02u %02u:%02u:%02u.%03u KST %s %s timeout=%u frameCount=%u recreate=%u "
                "switch=%u error=%u hdrChange=%u accessLost=%u encoderError=%u\r\n",
                t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds,
                summary ? "summary" : "change", state, counts[0], counts[1], counts[2], counts[3],
                counts[4], hdr, lost, encoder);
            if (n > 0 && n < static_cast<int>(sizeof(line))) appendDiagnostics(folder, line, n);
        }
        if (summary) {
            nextSummary = seen.now + 1000;
            for (auto& count : counts) count = 0;
            hdr = encoder = lost = 0;
        }
    }
};

} // namespace tv::bareum
