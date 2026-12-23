#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base=refs/heads/upstream
candidate=${1:-refs/remotes/upstream/main}
base=$(git rev-parse --verify "$base^{commit}")
candidate=$(git rev-parse --verify "$candidate^{commit}")
sources=macos/Sources/TailRemote
result=0

if ! git diff --quiet "$base" "$candidate" -- "$sources/ServerDirectAuth.swift"; then
    printf '%s\n' 'Review upstream changes to the inactive LAN authentication path.'
    git diff --stat "$base" "$candidate" -- "$sources/ServerDirectAuth.swift"
    result=1
fi

swap_helper() {
    git show "$1:$sources/UpdaterInstall.swift" | sed -n '/static func launchSwapHelper(/,/^    }/p'
}
if [[ "$(swap_helper "$base")" != "$(swap_helper "$candidate")" ]]; then
    printf '%s\n' 'Review upstream changes to the inactive update swap helper.'
    result=1
fi
exit "$result"
