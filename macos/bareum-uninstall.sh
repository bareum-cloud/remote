#!/bin/bash
set -euo pipefail
script_dir=$(cd "$(dirname "$0")" && pwd)
action=${0##*/}
action=${action#bareum-}
exec python3 "$script_dir/../scripts/bareum-installation.py" "${action%.sh}" "$@"
