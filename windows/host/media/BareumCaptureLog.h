#pragma once
#include "BareumCapture.h"
#include <cstdio>

namespace tv::bareum {

class CaptureLog {
    struct Counts {
        unsigned raw[5]{}, action[5]{};
        bool reported[5]{};
        unsigned hdr = 0, encoder = 0, lost = 0;
    } counts;
    uint64_t nextSummary = 0;
    std::string last;

public:
    void encoderError() { ++counts.encoder; }

    std::string record(const char* state, CaptureDecision decision, unsigned acquire,
                       bool hdrChanged, bool accessLost) {
        static constexpr const char* names[] = {"Timeout", "Frame", "Recreate", "DesktopSwitch", "Error"};
        const auto raw = static_cast<unsigned>(decision.raw);
        const auto action = static_cast<unsigned>(decision.action);
        ++counts.raw[raw];
        ++counts.action[action];
        counts.hdr += hdrChanged;
        counts.lost += accessLost;

        // 획득 결과가 성공과 시간 초과를 오가도 상태 변화로 세지 않는다.
        const bool summary = decision.seen.now >= nextSummary;
        // 다음 합계 전에 작업이 끝나도 정책이 바꾼 첫 결과는 남긴다.
        const bool overrideAction = raw != action && !counts.reported[action];
        if (!summary && last == state && !overrideAction) return {};
        if (overrideAction) counts.reported[action] = true;
        last = state;
        const auto& r = counts.raw;
        const auto& a = counts.action;
        char line[768];
        const int n = std::snprintf(line, sizeof(line),
            "%s %s acquire=%08X raw=%s action=%s timeout=%u frameCount=%u recreate=%u switch=%u error=%u "
            "actionTimeout=%u actionFrame=%u actionRecreate=%u actionSwitch=%u actionError=%u "
            "hdrChange=%u accessLost=%u encoderError=%u",
            summary ? "summary" : "change", state, acquire, names[raw], names[action],
            r[0], r[1], r[2], r[3], r[4], a[0], a[1], a[2], a[3], a[4],
            counts.hdr, counts.lost, counts.encoder);
        if (summary) {
            nextSummary = decision.seen.now + 1000;
            counts = {};
        }
        if (n <= 0 || n >= static_cast<int>(sizeof(line))) return {};
        return std::string(line, n);
    }
};

} // namespace tv::bareum
