#!/usr/bin/env bash
# Personal dev loop for this fork: build the tagged Debug app, sign it with a
# stable local certificate (so macOS keeps granted permissions), and relaunch.
#
#   scripts/dev-local.sh            build + relaunch once
#   scripts/dev-local.sh --watch    rebuild + relaunch whenever a source file changes
#
# Env overrides:
#   CMUX_TAG                 tag name (default: yc) -> app "cmux DEV yc", bundle com.cmuxterm.app.debug.yc
#   CMUX_DEV_SIGN_IDENTITY   code-signing certificate (default: "Floe Local Signing")
#   CMUX_WATCH_INTERVAL      poll seconds for --watch (default: 2)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

ZIG_DIR="$HOME/.local/zig/zig-aarch64-macos-0.16.0"
[[ -d "$ZIG_DIR" ]] && export PATH="$PATH:$ZIG_DIR"  # append: reload.sh installs CLI helpers into the first writable PATH dir

export CMUX_DEV_BACKEND_MODE=local
export CMUX_DEV_SKIP_AUTH="${CMUX_DEV_SKIP_AUTH:-1}"
export CMUX_DEV_SIGN_IDENTITY="${CMUX_DEV_SIGN_IDENTITY:-Floe Local Signing}"
TAG="${CMUX_TAG:-yc}"
INTERVAL="${CMUX_WATCH_INTERVAL:-2}"
WATCH_DIRS=(Sources CLI Packages Resources)
STAMP="$(mktemp -t cmux-dev-watch)"
trap 'rm -f "$STAMP"' EXIT

build() {
  local log="/tmp/cmux-dev-$TAG.log"
  echo "==> [$(date +%H:%M:%S)] building tag '$TAG' (log: $log)"
  touch "$STAMP"
  if ./scripts/reload.sh --tag "$TAG" --launch >"$log" 2>&1; then
    echo "==> [$(date +%H:%M:%S)] relaunched"
  else
    echo "!! build failed; last lines:"
    grep -E "error:|BUILD FAILED" "$log" | head -20 || tail -20 "$log"
  fi
}

build
[[ "${1:-}" == "--watch" ]] || exit 0

echo "==> watching ${WATCH_DIRS[*]} (Ctrl-C to stop)"
while sleep "$INTERVAL"; do
  changed="$(find "${WATCH_DIRS[@]}" -newer "$STAMP" -type f \
    \( -name '*.swift' -o -name '*.m' -o -name '*.h' -o -name '*.xcstrings' -o -name '*.json' \) \
    -not -path '*/.build/*' -print -quit 2>/dev/null || true)"
  if [[ -n "$changed" ]]; then
    echo "--> change: $changed"
    sleep 1  # let editors finish writing related files
    build
  fi
done
