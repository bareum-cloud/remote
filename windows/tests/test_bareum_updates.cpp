#include "updater/BareumUpdates.h"
#include "VirtualDisplay.h"
#include <cstdio>

#define CHECK(x) do { if (!(x)) { std::fprintf(stderr, "failed at %d: %s\n", __LINE__, #x); return 1; } } while (0)

int main() {
    using namespace tv::updater;
    RemoteManager host;
    CHECK(currentVersion() == "2.5.1");
    CHECK(host.snapshot().current == currentVersion());
    host.checkIfStale("en", "", 0);
    host.checkAsync("en", "");
    for (bool manual : {false, true}) {
        auto remote = host.checkNow("en", manual, "");
        auto panel = checkForUpdates("en", manual, "");
        for (const auto& result : {remote, panel}) {
            CHECK(!result.ok && !result.updateAvailable && result.error == bareum::unavailable);
            CHECK(result.currentVersion == currentVersion());
        }
    }
    CHECK(!host.installAvailable());
    CHECK(!host.installAvailable(true, 0, "en"));
    CHECK(host.snapshot().phase == RemotePhase::Idle);
    CHECK(downloadAndApplyUpdate({}, false, 0).error == bareum::unavailable);
    CHECK(runApplyUpdate({L"--apply-update"}) != 0);

    // 원격 목록을 읽지 못하면 고정 자료를 쓰고, 해시가 맞는 허용 주소만 추가한다.
    using namespace tv::vdd;
    CHECK(std::wstring(kManifestUrl) == L"https://updates.tailremote.com/latest.json");
    const auto pin = pinnedDriverSpec();
    const auto offline = mergeRemoteDriverManifest(pin, "");
    CHECK(offline.urls == pin.urls && offline.sha256 == pin.sha256 && !offline.urls.empty());
    const auto manifest = [](std::string hash) {
        return R"({"drivers":{"windows-x64-vdd":{"sha256":")" + hash +
               R"(","urls":["https://example.org/a","https://dl.tailremote.com/a"]}}})";
    };
    CHECK(mergeRemoteDriverManifest(pin, manifest("wrong")).urls == pin.urls);
    const auto merged = mergeRemoteDriverManifest(pin, manifest(pin.sha256));
    CHECK(merged.urls.size() == 1 && merged.urls.front() == "https://dl.tailremote.com/a");
    CHECK(merged.sha256 == pin.sha256);
    return 0;
}
