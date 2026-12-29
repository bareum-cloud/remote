#pragma once
#include "Updater.h"

namespace tv::updater::bareum {

// 가상 디스플레이 드라이버의 목록 조회와 앱 업데이트를 분리한다.
inline constexpr bool appUpdatesAllowed() { return false; }
inline constexpr char unavailable[] = "App updates are unavailable in this build.";

inline CheckResult unavailableCheck(const std::string& version = currentVersion()) {
    CheckResult result;
    result.currentVersion = version;
    result.error = unavailable;
    return result;
}

inline ApplyResult unavailableInstall() {
    return {false, unavailable};
}

} // namespace tv::updater::bareum
