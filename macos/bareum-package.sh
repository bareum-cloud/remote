#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
macos_dir=$PWD
repo_dir=$(cd .. && pwd)
python3 "$repo_dir/scripts/bareum-package.py" --check-source-url # Bareum

if [[ -n "${UPDATE_BASE_URL:-}" ]]; then
    printf '%s\n' 'UPDATE_BASE_URL must be empty for this build.' >&2
    exit 2
fi
mkdir -p .build
stage=$(mktemp -d "$macos_dir/.build/bareum-package.XXXXXX")
mkdir "$stage/macos"
cp Package.swift build.sh "$stage/macos/"
ditto Sources "$stage/macos/Sources"
ln -s "$macos_dir/Tests" "$stage/macos/Tests"
ditto Packaging "$stage/macos/Packaging"
ln -s "$repo_dir/tailrtc" "$stage/tailrtc"
ln -s "$repo_dir/shared" "$stage/shared"
ln -s "$repo_dir/web" "$stage/web"
ln -s "$repo_dir/scripts" "$stage/scripts"

(
    cd "$stage/macos"
    # 원본 빌드의 정리를 이번에 만든 시험 파일과 빈 경로로 한정한다.
    rm() {
        if [[ "${1:-}" != -rf ]]; then
            command rm "$@"
            return
        fi
        [[ $# == 2 ]] || return 2
        if [[ "$2" == "${ld_probe_dir:-}" && -d "$2" ]]; then
            find "$2" -mindepth 1 -maxdepth 1 -type f -exec /bin/rm -f {} +
            rmdir "$2"
        elif [[ "$2" != "$PWD/.build/TailRemote.app/Contents/Frameworks" || -e "$2" || -L "$2" ]]; then
            return 2
        fi
    }
    export SIGN_IDENTITY=- HARDENED_RUNTIME=0
    SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
    export SDKROOT
    export -f rm
    /bin/bash -c 'source "$0"' "$stage/macos/build.sh" --release
) >&2

app="$stage/Bareum Remote.app"
ditto "$stage/macos/.build/TailRemote.app" "$app"
python3 "$repo_dir/scripts/bareum-package.py" "$app"
codesign --force --sign "${BAREUM_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
python3 "$repo_dir/scripts/bareum-package.py" --check-signature "$app" >&2
printf '%s\n' "$app"
