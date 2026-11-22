#!/bin/zsh
set -eu
SUYE_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ ! -x "$SUYE_ROOT/dist/SUYE.app/Contents/MacOS/SUYE" ]]; then
  python3 "$SUYE_ROOT/scripts/build.py"
fi
open "$SUYE_ROOT/dist/SUYE.app"
