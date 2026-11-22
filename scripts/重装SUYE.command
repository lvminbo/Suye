#!/bin/zsh
set -eu
script_dir="$(cd -- "$(dirname -- "$0")" && pwd -P)"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
exec python3 "$script_dir/reinstall.py" "$@"
