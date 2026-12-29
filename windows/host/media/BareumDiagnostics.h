#pragma once
#include "BareumDesktop.h"
#include "BareumCaptureLog.h"
#include "../ProtectedFs.h"
#include <shlobj.h>
#include <cstdio>
#include <mutex>

namespace tv::bareum {

inline std::wstring diagnosticsFolder() {
    PWSTR root = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_ProgramData, 0, nullptr, &root))) return {};
    auto folder = fs::join(root, L"TailRemoteCaptureDiagnostics");
    CoTaskMemFree(root);
    return folder;
}

inline bool prepareDiagnosticsFolder(const std::wstring& folder) {
    if (!fs::isCurrentProcessElevated() || !fs::hasTrustedDirectoryAncestors(folder)) return false;
    if (GetFileAttributesW(folder.c_str()) == INVALID_FILE_ATTRIBUTES) {
        const auto sddl = L"O:BA" + fs::buildProtectedStagingSddl(true, {});
        PSECURITY_DESCRIPTOR sd = nullptr;
        if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(), SDDL_REVISION_1,
                                                                   &sd, nullptr)) return false;
        SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), sd, FALSE};
        const bool created = CreateDirectoryW(folder.c_str(), &security) != FALSE;
        const DWORD error = created ? ERROR_SUCCESS : GetLastError();
        LocalFree(sd);
        if (!created && error != ERROR_ALREADY_EXISTS) return false;
    }
    // 이미 있는 폴더의 권한은 고치지 않는다. 안에 든 파일의 권한은 그대로 남기 때문이다.
    return fs::isTrustedSecurityObject(folder, /*expectDirectory=*/true, /*forbiddenWriteMask=*/0,
                                       /*allowInheritOnly=*/false, /*adminOnlyDirectory=*/true);
}

inline bool diagnosticsEnabled(const std::wstring& folder) {
    return prepareDiagnosticsFolder(folder) && fs::isRegularFile(fs::join(folder, L"capture-diag.on"));
}

inline HANDLE openDiagnosticsLog(const std::wstring& path) {
    PSECURITY_DESCRIPTOR sd = nullptr;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(L"O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)",
                                                               SDDL_REVISION_1, &sd, nullptr)) {
        return INVALID_HANDLE_VALUE;
    }
    SECURITY_ATTRIBUTES security{sizeof(SECURITY_ATTRIBUTES), sd, FALSE};
    HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA | FILE_READ_ATTRIBUTES, FILE_SHARE_READ,
                              &security, OPEN_ALWAYS, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    LocalFree(sd);
    return file;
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
        HANDLE file = openDiagnosticsLog(active);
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
    uint64_t nextCheck = 0;
    bool enabled = false;
    CaptureLog log;

public:
    void encoderError() { if (enabled) log.encoderError(); }

    void record(const Display& display, const char* mode, CaptureDecision decision) {
        const auto& seen = decision.seen;
        if (seen.now >= nextCheck) {
            nextCheck = seen.now + 1000;
            if (folder.empty()) folder = diagnosticsFolder();
            enabled = diagnosticsEnabled(folder);
            if (!enabled) {
                log = {};
                return;
            }
        }
        if (!enabled) return;
        static constexpr const char* names[] = {"unknown", "default", "secure", "window"};
        char state[256];
        const auto& b = display.bounds;
        std::snprintf(state, sizeof(state),
            "desktop=%s mode=%s rotation=%u bounds=%ldx%ld frame=%ux%u duplicate=%08lX failure=%08lX",
            names[static_cast<unsigned>(seen.input)], mode,
            rotated(details.rotation) ? (details.rotation - 1) * 90 : 0,
            b.right - b.left, b.bottom - b.top, details.width, details.height,
            static_cast<unsigned long>(details.duplicate), static_cast<unsigned long>(details.failure));
        const auto entry = log.record(state, decision, static_cast<unsigned>(details.acquire),
                                      details.hdrChanged, details.acquire == DXGI_ERROR_ACCESS_LOST);
        if (entry.empty()) return;
        const auto t = koreaTime();
        char line[832];
        const int n = std::snprintf(line, sizeof(line),
            "%04u-%02u-%02u %02u:%02u:%02u.%03u KST %s\r\n",
            t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, t.wMilliseconds, entry.c_str());
        if (n > 0 && n < static_cast<int>(sizeof(line))) appendDiagnostics(folder, line, n);
    }
};

} // namespace tv::bareum
