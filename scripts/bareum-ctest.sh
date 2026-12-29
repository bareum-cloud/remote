#!/usr/bin/env bash
# TailRTC C 시험을 돌린다. 쓰는 법: scripts/bareum-ctest.sh <빌드 폴더>
# test_session 의 묶음 크기(peak_burst)와 걸린 시간(elapsed_us) 확인은 실제 시계로 재므로 함께 쓰는 실행기가 잠깐 멈추면 어긋난다.
# 그 둘로 떨어졌을 때만 세 번까지 다시 돌린다. 다른 까닭이면 바로 실패한다.
set -uo pipefail
dir="$1"; timing='CHECK failed at .*session/audio\.c:[0-9]+: (peak_burst <= 30|elapsed_us <= 35000u)'
ctest --test-dir "${dir}" --output-on-failure -E '^test_session$' || exit 1
for try in 1 2 3; do
  out=$(ctest --test-dir "${dir}" --output-on-failure -R '^test_session$' --no-tests=error 2>&1) && { printf '%s\n' "${out}"; exit 0; }
  printf '%s\n' "${out}"
  grep -qE "${timing}" <<<"${out}" || exit 1
  echo "시계로 재는 확인만 어긋났다 (${try}/3)"
done
exit 1
