#!/bin/sh
# Dev loop for the Swift frontend of Examples/ElementaryCounter (#43): starts the host in dev mode
# (WINGS_DEV_FRONTEND: serves Web/ from the source tree and reloads on changes), watches the Swift
# sources of the frontend, the shared types and WingsClient, and rebuilds on every save.
#
#   Scripts/dev-elementary-example.sh            # edit, save, the window updates; Ctrl-C to stop
#   Scripts/dev-elementary-example.sh --measure  # one real edit, prints save → visible time, restores it
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
EX="$ROOT/Examples/ElementaryCounter"
WEB="$EX/Host/Sources/ElementaryCounter/Web"
SOURCES="$EX/Frontend/Sources $EX/Shared/Sources $ROOT/Sources/WingsClient $ROOT/Sources/WingsShared"
MEASURE=0
[ "${1:-}" = "--measure" ] && MEASURE=1

# Skip wasm-opt while developing: a change shows up in ~2–3 s instead of ~9 s.
export WINGS_WASM_OPTIMIZE=0

now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

Scripts/build-elementary-example.sh > "${TMPDIR:-/tmp}/wings-dev-build.log" 2>&1 || {
  grep -E "error:" "${TMPDIR:-/tmp}/wings-dev-build.log" | head -10; exit 1; }

(cd "$EX/Host" && swift build -q)
HOST="$(cd "$EX/Host" && swift build --show-bin-path)/ElementaryCounter"
LOG=$(mktemp)
MARK=$(mktemp)
WINGS_DEV_FRONTEND="$WEB" "$HOST" > "$LOG" 2>&1 &
HOST_PID=$!
trap 'kill $HOST_PID 2>/dev/null; rm -f "$LOG" "$MARK"' EXIT INT TERM

loads() { grep -c "Wings: page loaded" "$LOG" || true; }
wait_for_load() { # previous count → waits until a new "page loaded" appears (max 60 s)
  i=0
  while [ "$(loads)" -le "$1" ] && [ $i -lt 600 ]; do sleep 0.1; i=$((i + 1)); done
}

wait_for_load 0
echo "Dev loop running: edit Swift files in Frontend/, Shared/ or WingsClient/ and save."

rebuild() {
  start=$(now_ms)
  before=$(loads)
  if Scripts/build-elementary-example.sh > "$MARK.build" 2>&1; then
    built=$(now_ms)
    wait_for_load "$before"
    shown=$(now_ms)
    echo "rebuilt in $((built - start)) ms, page reloaded $((shown - built)) ms later (save → visible $((shown - ${1:-$start})) ms)"
  else
    grep -E "error:" "$MARK.build" | head -5
    echo "build failed – fix and save again"
  fi
}

if [ $MEASURE = 1 ]; then
  FILE="$EX/Frontend/Sources/CounterFrontend/main.swift"
  cp "$FILE" "$MARK.orig"
  trap 'cp "$MARK.orig" "$FILE"; kill $HOST_PID 2>/dev/null; rm -f "$LOG" "$MARK" "$MARK.orig" "$MARK.build"' EXIT INT TERM
  saved=$(now_ms)
  sed -i '' 's/"Reset on host"/"Reset on host (edited)"/' "$FILE"
  rebuild "$saved"
  cp "$MARK.orig" "$FILE"
  echo "restoring the original source …"
  rebuild
  exit 0
fi

touch "$MARK"
while :; do
  sleep 0.5
  # shellcheck disable=SC2086
  if [ -n "$(find $SOURCES -type f -name '*.swift' -newer "$MARK" 2>/dev/null | head -1)" ]; then
    saved=$(now_ms)
    touch "$MARK"
    rebuild "$saved"
  fi
done
