#!/bin/sh
# End-to-end test of the `wings` CLI (#13): creates a fresh project from the JS template (with this
# checkout as the Wings dependency), builds it, runs its page specs in the real webview, type-checks
# its frontend against the generated wings.d.ts, runs its frontend tests without the host (Node) and
# makes a signed .app with `wings bundle` and runs the page specs from inside it (skipped with
# WINGS_CLI_SKIP_RELEASE=1: a cold release build compiles swift-syntax, ~2 min on an M4, much longer on CI).
#
#   Scripts/test-cli.sh           # JavaScript template (also in CI, workflow cli.yml)
#   Scripts/test-cli.sh --swift   # Swift template: needs swiftly + the Wasm SDK; cold ~5 min, local only
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
TMP=$(mktemp -d)
START=$(date +%s)
step() { echo "== $1 (+$(( $(date +%s) - START ))s)"; }
trap 'rm -rf "$TMP"' EXIT

step "build the CLI"
swift build -q --product wings
WINGS="$(swift build --show-bin-path)/wings"

if [ "${1:-}" = "--swift" ]; then
  "$WINGS" new CliSwift --template swift --wings-path "$ROOT" --in "$TMP" >/dev/null
  cd "$TMP/CliSwift"
  step "wings build (Wasm frontend + host, release)"
  "$WINGS" build | tail -2
  step "page specs (real webview)"
  swift build -q
  WINGS_SELFTEST=1 WINGS_PAGE_TIMEOUT=60 swift run -q CliSwift
  step done
  echo "CLI (Swift template) OK"
  exit 0
fi

"$WINGS" new CliCheck --wings-path "$ROOT" --in "$TMP" >/dev/null
cd "$TMP/CliCheck"
step build
swift build -q
step "page specs (real webview)"
WINGS_SELFTEST=1 WINGS_PAGE_TIMEOUT=60 swift run -q CliCheck
step "frontend type check (tsc)"
[ -d "$ROOT/Tools/typecheck/node_modules/typescript" ] || (cd "$ROOT/Tools/typecheck" && npm install --no-fund --no-audit --silent)
"$ROOT/Tools/typecheck/node_modules/.bin/tsc" --noEmit --strict --allowJs --checkJs --target ES2022 --module ESNext \
  --lib ES2022,DOM Sources/CliCheck/Frontend/app.js Sources/CliCheck/Frontend/wings.d.ts
step "frontend tests without the host"
(cd Tests/Frontend && npm install --no-fund --no-audit --silent && npm test 2>&1 | tail -8)
step "wings types (up to date), wings bundle"
"$WINGS" types | grep -q "up to date"
if [ "${WINGS_CLI_SKIP_RELEASE:-0}" = "1" ]; then
  echo "(release build and bundle skipped)"
else
  "$WINGS" bundle | tail -2
  APP="dist/CliCheck.app"
  codesign --verify --deep --strict "$APP"
  step "page specs from inside the .app"
  WINGS_SELFTEST=1 WINGS_PAGE_TIMEOUT=60 "$APP/Contents/MacOS/CliCheck"
fi
step done; echo "CLI OK"
