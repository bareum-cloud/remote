#include "../host/media/BareumCapture.h"
#include "../host/media/BareumCaptureLog.h"
#include "../host/updater/BareumUpdates.h"
#include <cstdio>
#include <cstdlib>

using namespace tv;
using namespace tv::bareum;
#define CHECK(x) do { if (!(x)) { std::fprintf(stderr, "failed at %d: %s\n", __LINE__, #x); std::exit(1); } } while (0)

int main() {
    namespace updates = tv::updater::bareum;
    CHECK(!updates::appUpdatesAllowed());
    const auto check = updates::unavailableCheck("2.5.1");
    CHECK(!check.ok && !check.updateAvailable && check.currentVersion == "2.5.1" && !check.error.empty());
    CHECK(!updates::unavailableInstall().ok && updates::unavailableInstall().error == check.error);
    using enum CaptureResult;
    using enum Input;
    CHECK(!rotated(0) && !rotated(1));
    struct Desc { unsigned Rotation; } desc{};
    struct Output {
        unsigned rotation;
        long GetDesc(Desc* out) { out->Rotation = rotation; return 0; }
    } first{1}, refreshed{4};
    CHECK(rotationStatus(&first, desc, -1) == 0);
    CHECK(shouldRetryDuplicateOutputRefresh(0x887A0002L));
    for (unsigned r : {2u, 3u, 4u}) {
        refreshed.rotation = r;
        CHECK(rotationStatus(&refreshed, desc, -1) == -1);
        CHECK(desc.Rotation == r);
    }
    struct Sync { bool attachedToInput, mismatch, isSecure; };
    CHECK(verifiedSecure(Sync{true, false, true}));
    CHECK(!verifiedSecure(Sync{false, true, true}));
    CHECK(inputKind(Sync{false, false, false}) == Unknown);
    CHECK(inputKind(Sync{false, true, false}) == Default);
    const Sync attached{true, false, true};
    CHECK(openMode(false, true, attached) == OpenMode::SecureGdi);
    CHECK(openMode(false, true, Sync{false, false, false}) == OpenMode::Retry);
    CHECK(openMode(false, true, Sync{true, false, false}) == OpenMode::Normal);
    CHECK(openMode(true, true, attached) == OpenMode::Normal);
    CHECK(openMode(false, false, attached) == OpenMode::Normal);
    CHECK(classifyDuplicationError(0x887A0004L) == DuplicationErrorKind::Permanent);
    CHECK(shouldActivateSecureGdiFallback(DuplicationErrorKind::Permanent, false, true));
    CHECK(!shouldActivateSecureGdiFallback(DuplicationErrorKind::Permanent, true, false));

    struct Rect { int left, top, right, bottom; };
    Rect a{0,0,1200,1920};
    CHECK(!boundsChanged(true, a, a));
    CHECK(boundsChanged(false, a, a));
    CHECK(boundsChanged(true, a, Rect{1,0,1201,1920}));
    CHECK(boundsChanged(true, a, Rect{0,0,1920,1200}));

    int errors = 0;
    std::string message;
    SecureCapture worker;
    auto step = [&](uint64_t ms, CaptureResult result, bool received = false,
                    bool gdi = false, Input input = Secure) {
        return worker.result(ms, input, result, received, gdi, errors, message);
    };
    CHECK(!worker.open(0, Secure, errors));
    for (int i = 0; i < 1000; ++i) {
        CHECK(step(i, Recreate) == Recreate);
        CHECK(!worker.open(i, Secure, errors));
    }
    CHECK(step(1200, DesktopSwitch) == DesktopSwitch);
    CHECK(!worker.open(1500, Unknown, errors));
    CHECK(!worker.open(1999, Secure, errors));
    CHECK(step(2000, DesktopSwitch) == DesktopSwitch);
    CHECK(worker.open(2001, Secure, errors));
    CHECK(step(2020, Frame, true, true) == Frame);
    CHECK(worker.deadline == 4000);
    worker.encoded();
    CHECK(worker.gdi && !worker.deadline);
    CHECK(!useHdr(true, worker.gdi) && !useHdr(false, worker.gdi));
    CHECK(retryDelay(Recreate, true) == 150 && retryDelay(Recreate, false) == 0);
    CHECK(step(4000, Recreate, true, true) == Recreate);
    CHECK(worker.open(4001, Secure, errors));
    CHECK(step(6000, Recreate, false, true) == Error);
    CHECK(!message.empty());
    CHECK(step(6150, Timeout, false, true) == Error);
    CHECK(step(6300, Frame, true, true) == Frame);
    worker.encoded();
    CHECK(step(6400, DesktopSwitch, true, true, Default) == DesktopSwitch);
    CHECK(!worker.gdi && !worker.deadline);
    CHECK(useHdr(true, worker.gdi));
    CHECK(!worker.open(6500, Secure, errors));
    CHECK(step(7100, Timeout, false, false, Default) == Timeout);
    CHECK(!worker.deadline);
    CHECK(!worker.open(8000, Secure, errors));
    CHECK(step(9999, Timeout) == Timeout);
    CHECK(step(10000, Timeout) == Recreate);
    CHECK(worker.open(10001, Secure, errors));

    // 실제 작업의 호출 순서로 한 객체가 계속 ACCESS_LOST 이후 Timeout만 돌려준다.
    struct LostCapture {
        uint64_t now = 0;
        CaptureResult captureFrame(unsigned wait, bool, std::string*) {
            now += wait;
            return CaptureResult::Timeout;
        }
        bool receivedFrame() const { return false; }
        bool cursorOnly() const { return false; }
        bool usingSecureGdi() const { return false; }
    } desktop;
    worker = {};
    CHECK(!worker.open(0, Secure, errors));
    auto observe = [&](CaptureResult raw) {
        CHECK(raw == Timeout);
        return Observation{desktop.now, Secure, false};
    };
    for (int i = 0; i < 19; ++i)
        CHECK(worker.capture(desktop, 100, false, errors, message, observe).action == Timeout);
    const auto lost = worker.capture(desktop, 100, false, errors, message, observe);
    CHECK(lost.raw == Timeout && lost.action == Recreate);
    CHECK(desktop.now == 2000 && worker.open(desktop.now, Secure, errors));
    desktop.now = 3900;
    const auto expired = worker.capture(desktop, 100, false, errors, message, observe);
    CHECK(expired.raw == Timeout && expired.action == Error);
    const auto switched = worker.capture(desktop, 100, false, errors, message,
        [](CaptureResult) { return Observation{4100, Default, true}; });
    CHECK(switched.raw == Timeout && switched.action == DesktopSwitch);

    CaptureLog log;
    CHECK(log.record("dxgi", lost, 0x887A0026, false, true).find("raw=Timeout action=Recreate") != std::string::npos);
    for (unsigned i = 1; i < 100; ++i) {
        const auto result = i % 2 ? Frame : Timeout;
        CHECK(log.record("dxgi", {{2000 + i * 10, Secure, false}, result, result},
                         i % 2 ? 0 : 0x887A0027, false, false).empty());
    }
    const auto line = log.record("dxgi", expired, 0x887A0027, false, false);
    CHECK(line.find("raw=Timeout action=Error") != std::string::npos);
    CHECK(line.find("acquire=887A0027") != std::string::npos);
    CHECK(line.find("timeout=50 frameCount=50") != std::string::npos);
    CHECK(line.find("actionTimeout=49") != std::string::npos);
    CHECK(line.find("actionError=1") != std::string::npos);
    const CaptureDecision retry{{4050, Secure, false}, Error, Recreate};
    CHECK(log.record("dxgi", retry, 0, false, false).find("raw=Error action=Recreate") != std::string::npos);
    CHECK(log.record("dxgi", retry, 0, false, false).empty());
    CHECK(log.record("gdi_secure", switched, 0, false, false).starts_with("change "));

    // HDR 복제에서 GDI를 고른 뒤 기존 객체를 버리고 SDR로 다시 연다.
    worker = {};
    CHECK(!worker.open(0, Secure, errors));
    CHECK(step(30, Frame, true) == Frame);
    worker.encoded();
    CHECK(step(50, Recreate, false, true) == Recreate);
    CHECK(worker.open(200, Secure, errors) && !useHdr(true, worker.gdi));
    CHECK(worker.deadline == 2050);
    CHECK(step(300, Frame, true, true) == Frame);
    CHECK(worker.deadline == 2050);
    worker.encoded();
    CHECK(!worker.deadline);

    // 첫 인코딩이 실패하면 같은 그림을 보관하고 시간 초과 뒤에 다시 인코딩한다.
    for (const auto retryAt : {50, 2001}) {
        worker = {};
        CHECK(!worker.open(0, Secure, errors));
        CHECK(step(30, Frame, true) == Frame);
        CHECK(worker.deadline == 2000);
        CHECK(step(retryAt, Timeout, true) == Timeout);
        worker.encoded();
        CHECK(!worker.deadline);
        CHECK(step(retryAt + 2000, Timeout, true) == Timeout);
        CHECK(!worker.gdi);
    }

    // 첫 복제 그림의 표시 시각은 0일 수 있다. 다음 그림부터 커서 변경과 나눈다.
    worker = {};
    CHECK(!worker.open(0, Secure, errors));
    const bool firstCursorOnly = dxgiCursorOnly(false, 0);
    CHECK(!firstCursorOnly && dxgiCursorOnly(true, 0) && !dxgiCursorOnly(true, 1));
    CHECK(worker.result(30, Secure, Frame, true, false, errors, message, firstCursorOnly) == Frame);
    worker.encoded();
    CHECK(step(2030, Timeout, true) == Timeout);
    CHECK(!worker.gdi && !worker.deadline);

    // 복제를 잃어 보관한 그림이 사라지면 인코딩 성공이 기한을 지우지 않는다.
    worker = {};
    CHECK(!worker.open(0, Secure, errors));
    CHECK(step(30, Frame, true) == Frame);
    CHECK(step(50, Timeout) == Timeout);
    worker.encoded();
    CHECK(worker.deadline == 2000);

    // 다시 열 때 이전 객체에서 인코딩하지 못한 그림을 버린다.
    worker = {};
    CHECK(!worker.open(0, Secure, errors));
    CHECK(step(30, Frame, true) == Frame);
    CHECK(!worker.open(100, Secure, errors));
    worker.encoded();
    CHECK(worker.deadline == 2000);
    CHECK(step(1999, Timeout) == Timeout);
    CHECK(step(2000, Timeout) == Recreate);
    CHECK(worker.open(2000, Secure, errors));

    // 인코딩을 기다리는 전체 그림이 없으면 커서 변경은 기한을 지우지 않는다.
    worker = {};
    CHECK(!worker.open(100, Secure, errors));
    CHECK(worker.result(300, Secure, Frame, true, false, errors, message, true) == Frame);
    worker.encoded();
    CHECK(worker.deadline == 2100);
    CHECK(worker.result(2100, Secure, Frame, true, false, errors, message, true) == Recreate);
    CHECK(worker.open(2250, Secure, errors));

    // 한 객체에서 정상 정지 화면을 재전송하다가 복제가 끊긴다.
    worker = {};
    CHECK(step(0, Frame, true) == Frame);
    worker.encoded();
    for (int i = 250; i <= 5000; i += 250) CHECK(step(i, Timeout, true) == Timeout);
    CHECK(!worker.deadline);
    for (int i = 5001; i < 7001; ++i) CHECK(step(i, Timeout) == Timeout);
    CHECK(step(7001, Timeout) == Recreate);
    CHECK(worker.open(7002, Secure, errors));
    CHECK(step(7003, Frame, true, true) == Frame);
    worker.encoded();
    CHECK(step(9100, Timeout, true, true) == Timeout);
    CHECK(worker.gdi && !worker.deadline);

    // 생성 실패의 15번째 결과를 기존 종료 검사보다 먼저 처리한다.
    worker = {};
    for (int i = 0; i < 15; ++i) {
        const auto now = i * 150;
        const bool useGdi = worker.open(now, Secure, errors);
        if (i == 14) {
            CHECK(useGdi && errors == 0);
            break;
        }
        CHECK(!useGdi);
        CHECK(worker.openFailed({uint64_t(now), Secure, false}, errors, message).action == Error);
        ++errors;
        CHECK(errors < 15);
    }
    CHECK(errors == 0 && worker.open(2100, Secure, errors));
    worker = {};
    CHECK(!worker.open(0, Secure, errors));
    errors = 14;
    const auto failed = worker.openFailed({2100, Secure, false}, errors, message);
    CHECK(failed.raw == Error && failed.action == Recreate);
    CHECK(errors == 0 && worker.open(2100, Secure, errors));
    message = "BitBlt failed";
    CHECK(step(4100, Error, false, true) == Error && message == "BitBlt failed");

    for (auto input : {Default, Window}) {
        worker = {};
        CHECK(!worker.open(0, input, errors));
        CHECK(step(2001, Timeout, false, false, input) == Timeout);
        CHECK(!worker.gdi && !worker.deadline);
    }
    CHECK(!worker.open(0, Secure, errors));
    CHECK(step(1999, Frame, true) == Frame);
    worker.encoded();
    CHECK(step(8000, Timeout, true) == Timeout);
    CHECK(!worker.gdi && !worker.deadline);
    CHECK(step(8100, Frame, true, true) == Frame);
    worker.encoded();
    CHECK(worker.gdi && !worker.deadline);
    CHECK(step(8200, Recreate, true, true, Unknown) == Recreate);
    CHECK(worker.open(8201, Unknown, errors));
    CHECK(step(8300, DesktopSwitch, false, false, Default) == DesktopSwitch);
    CHECK(!worker.gdi && !worker.deadline);
    std::puts("Secure capture tests passed");
}
