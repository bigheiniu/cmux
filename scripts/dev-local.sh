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
#   CMUX_DEV_INSTALL_APP     also install the build here (default: /Applications/cmux.app;
#                            only replaces an app with this tag's bundle id; empty = off)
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

# The build is also installed as INSTALL_APP so Spotlight/Dock find it as "cmux".
# Only an app carrying this tag's debug bundle id is ever replaced, never the
# release cmux (com.cmuxterm.app). CMUX_DEV_INSTALL_APP= (empty) disables it.
INSTALL_APP="${CMUX_DEV_INSTALL_APP-/Applications/cmux.app}"
BUILT_APP="$HOME/Library/Developer/Xcode/DerivedData/cmux-$TAG/Build/Products/Debug/cmux DEV $TAG.app"
TAG_BUNDLE_ID="com.cmuxterm.app.debug.$TAG"

install_app() {
  [[ -n "$INSTALL_APP" ]] || return 1
  if [[ -e "$INSTALL_APP" ]]; then
    local current
    current="$(defaults read "$INSTALL_APP/Contents/Info.plist" CFBundleIdentifier 2>/dev/null || true)"
    if [[ "$current" != "$TAG_BUNDLE_ID" ]]; then
      echo "!! $INSTALL_APP is $current, not $TAG_BUNDLE_ID; leaving it alone"
      return 1
    fi
  fi
  osascript -e "quit app id \"$TAG_BUNDLE_ID\"" >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do pgrep -f "cmux DEV $TAG.app/Contents/MacOS|$INSTALL_APP/Contents/MacOS" >/dev/null || break; sleep 0.5; done
  rm -rf "$INSTALL_APP.new"
  ditto "$BUILT_APP" "$INSTALL_APP.new"
  rm -rf "$INSTALL_APP"
  mv "$INSTALL_APP.new" "$INSTALL_APP"
  mdimport "$INSTALL_APP" 2>/dev/null || true
  open "$INSTALL_APP"
}

build() {
  local log="/tmp/cmux-dev-$TAG.log"
  echo "==> [$(date +%H:%M:%S)] building tag '$TAG' (log: $log)"
  touch "$STAMP"
  local launch=(--launch)
  [[ -n "$INSTALL_APP" ]] && launch=()
  if ./scripts/reload.sh --tag "$TAG" ${launch[@]+"${launch[@]}"} >"$log" 2>&1; then
    if [[ -n "$INSTALL_APP" ]] && install_app; then
      echo "==> [$(date +%H:%M:%S)] installed $INSTALL_APP and relaunched"
    else
      echo "==> [$(date +%H:%M:%S)] relaunched"
    fi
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
