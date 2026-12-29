#include "media/BareumDiagnostics.h"

using namespace tv;

#define CHECK(condition)                                                         \
    do {                                                                         \
        if (!(condition)) {                                                       \
            std::fprintf(stderr, "FAIL: %s (%d)\n", #condition, __LINE__);         \
            return 1;                                                            \
        }                                                                        \
    } while (0)

namespace {

bool createMarker(const std::wstring& folder) {
    const auto marker = fs::join(folder, L"capture-diag.on");
    HANDLE file = CreateFileW(marker.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
    return file != INVALID_HANDLE_VALUE && CloseHandle(file);
}

bool canOpenDirectory(const std::wstring& path, DWORD access) {
    HANDLE handle = CreateFileW(path.c_str(), access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                                nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
    if (handle == INVALID_HANDLE_VALUE) return false;
    CloseHandle(handle);
    return true;
}

int checkNonAdminDirectoryAccess(const std::wstring& root, const std::wstring& folder) {
    HANDLE process = nullptr;
    CHECK(OpenProcessToken(GetCurrentProcess(), TOKEN_DUPLICATE | TOKEN_QUERY, &process));
    alignas(DWORD) BYTE adminSid[SECURITY_MAX_SID_SIZE]{};
    DWORD sidSize = sizeof(adminSid);
    CHECK(CreateWellKnownSid(WinBuiltinAdministratorsSid, nullptr, adminSid, &sidSize));
    SID_AND_ATTRIBUTES disabled{adminSid, 0};
    HANDLE restricted = nullptr;
    const BOOL created = CreateRestrictedToken(process, DISABLE_MAX_PRIVILEGE, 1, &disabled,
                                               0, nullptr, 0, nullptr, &restricted);
    CloseHandle(process);
    CHECK(created);
    const BOOL impersonating = ImpersonateLoggedOnUser(restricted);
    CloseHandle(restricted);
    CHECK(impersonating);

    const bool canCreateUnderRoot = canOpenDirectory(root, FILE_ADD_SUBDIRECTORY);
    const bool rootCanDeleteChild = canOpenDirectory(root, FILE_DELETE_CHILD);
    const bool canAddFile = canOpenDirectory(folder, FILE_ADD_FILE);
    const bool canDeleteFolder = canOpenDirectory(folder, DELETE);
    const bool canChangeAcl = canOpenDirectory(folder, WRITE_DAC);
    CHECK(RevertToSelf());

    std::printf("ProgramData FILE_ADD_SUBDIRECTORY without Administrators: %s\n",
                canCreateUnderRoot ? "allowed" : "denied");
    CHECK(!rootCanDeleteChild);
    CHECK(!canAddFile);
    CHECK(!canDeleteFolder);
    CHECK(!canChangeAcl);
    return 0;
}

} // namespace

int main() {
    const auto diagnostics = bareum::diagnosticsFolder();
    CHECK(fs::filename(diagnostics) == L"TailRemoteCaptureDiagnostics");
    const auto root = fs::parentPath(diagnostics);
    CHECK(!root.empty());
    const auto folder = fs::join(root, L"TailRemoteCaptureDiagnostics-Test-" + fs::randomHexNonce());

    if (!fs::isCurrentProcessElevated()) {
        CHECK(!bareum::diagnosticsEnabled(folder));
        CHECK(!fs::exists(folder));
        std::puts("PASS: non-elevated diagnostics remain disabled");
        return 0;
    }

    CHECK(!bareum::diagnosticsEnabled(folder));
    CHECK(fs::isDirectory(folder));
    const auto active = fs::join(folder, L"capture-diag.log");
    const auto previous = fs::join(folder, L"capture-diag.1.log");
    bareum::appendDiagnostics(folder, "x", 1);
    CHECK(!fs::exists(active));

    CHECK(createMarker(folder));
    CHECK(bareum::diagnosticsEnabled(folder));
    constexpr DWORD maxLogSize = 256 * 1024;
    const std::string fullLog(maxLogSize, 'x');
    uint64_t size = 0;
    bareum::appendDiagnostics(folder, fullLog.data(), maxLogSize);
    CHECK(fs::fileSize(active, size) && size == maxLogSize);
    bareum::appendDiagnostics(folder, "y", 1);
    CHECK(fs::fileSize(active, size) && size == 1);
    CHECK(fs::fileSize(previous, size) && size == maxLogSize);

    const auto marker = fs::join(folder, L"capture-diag.on");
    CHECK(MoveFileW(marker.c_str(), fs::join(folder, L"capture-diag.off").c_str()));
    CHECK(!bareum::diagnosticsEnabled(folder));
    bareum::appendDiagnostics(folder, "z", 1);
    CHECK(fs::fileSize(active, size) && size == 1);

    const auto wrongAcl = fs::join(folder, L"wrong-acl");
    CHECK(fs::ensureProtectedDirectory(wrongAcl, L"O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FR;;;BU)"));
    CHECK(createMarker(wrongAcl));
    CHECK(!bareum::diagnosticsEnabled(wrongAcl));
    CHECK(!bareum::prepareDiagnosticsFolder(wrongAcl));

    const auto writableParent = fs::join(folder, L"writable-parent");
    CHECK(fs::ensureProtectedDirectory(writableParent, L"O:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x40;;;BU)"));
    const auto underWritableParent = fs::join(writableParent, L"diagnostics");
    CHECK(!bareum::prepareDiagnosticsFolder(underWritableParent));
    CHECK(!fs::exists(underWritableParent));

    const auto userSid = fs::currentUserSidString();
    CHECK(!userSid.empty());
    if (userSid != L"S-1-5-18") {
        const auto wrongOwner = fs::join(folder, L"wrong-owner");
        const auto sddl = L"O:" + userSid + fs::buildProtectedStagingSddl(true, {});
        CHECK(fs::ensureProtectedDirectory(wrongOwner, sddl.c_str()));
        CHECK(createMarker(wrongOwner));
        CHECK(!bareum::diagnosticsEnabled(wrongOwner));
        CHECK(!bareum::prepareDiagnosticsFolder(wrongOwner));
        if (int result = checkNonAdminDirectoryAccess(root, folder); result != 0) return result;
    }

    std::puts("PASS: protected diagnostics folder, opt-in, and rotation");
    return 0;
}
