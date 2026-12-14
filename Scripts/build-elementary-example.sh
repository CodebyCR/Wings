#!/bin/sh
# Builds the Swift (ElementaryUI) frontend of Examples/ElementaryCounter to WebAssembly and puts it into
# the host's Web/app folder, ready to be served from wings://app (#7).
#
#   Scripts/build-elementary-example.sh            # then: cd Examples/ElementaryCounter/Host && swift run
#
# Uses the swift.org toolchain from .swift-version and the Embedded Swift SDK for WebAssembly
# (Scripts/wasm-check.sh --install sets both up), plus JavaScriptKit's PackageToJS plugin.
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
VERSION=$(cat .swift-version)
SDK="swift-${VERSION}-RELEASE_wasm${WINGS_WASM_FLAVOR-}"
FRONTEND=Examples/ElementaryCounter/Frontend
OUT="$ROOT/Examples/ElementaryCounter/Host/Sources/ElementaryCounter/Web/app"

start=$(date +%s)
: "${OUT:?}"
# Build into a side folder and swap at the end, so a host in dev mode (WINGS_DEV_FRONTEND) never
# reloads a half-written app.
FINAL="$OUT"
OUT="$FINAL.new"
rm -rf "$OUT"
mkdir -p "$OUT"
# The plugin runs sandboxed and may only write inside the package unless a folder is allowed.
# WINGS_WASM_OPTIMIZE=0 skips wasm-opt (dev loop: ~2 s instead of ~9 s per change, 3× larger .wasm).
OPTIMIZE=""
[ "${WINGS_WASM_OPTIMIZE:-1}" = "0" ] && OPTIMIZE="--no-optimize"
# shellcheck disable=SC2086
(cd "$FRONTEND" && swiftly run swift package --swift-sdk "$SDK" --allow-writing-to-directory "$OUT" js -c release $OPTIMIZE --output "$OUT")
seconds=$(( $(date +%s) - start ))

# PackageToJS imports its WASI shim by npm name ('@bjorn3/browser_wasi_shim'), which a page can't
# resolve without a bundler, and --use-cdn would load it from the internet (and break the CSP).
# So ship the shim next to the app and point the import at it.
SHIM_VERSION=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["dependencies"]["@bjorn3/browser_wasi_shim"])' "$OUT/package.json")
TMP=$(mktemp -d)
(cd "$TMP" && npm pack "@bjorn3/browser_wasi_shim@$SHIM_VERSION" --silent >/dev/null && tar xzf ./*.tgz)
mkdir -p "$OUT/vendor/browser_wasi_shim"
cp "$TMP"/package/dist/*.js "$OUT/vendor/browser_wasi_shim/"
cp "$TMP"/package/LICENSE* "$OUT/vendor/browser_wasi_shim/" 2>/dev/null || true
rm -rf "$TMP"
sed -i '' "s|from '@bjorn3/browser_wasi_shim'|from '../vendor/browser_wasi_shim/index.js'|" "$OUT/platforms/browser.js"
grep -q "vendor/browser_wasi_shim/index.js" "$OUT/platforms/browser.js" || { echo "couldn't patch the WASI shim import" >&2; exit 1; }

# Only what the browser loads.
rm -f "$OUT"/*.d.ts "$OUT"/platforms/*.d.ts "$OUT"/platforms/node.js "$OUT/package.json"

rm -rf "$FINAL"
mv "$OUT" "$FINAL"
OUT="$FINAL"

WASM=$(ls "$OUT"/*.wasm)
bytes=$(wc -c < "$WASM" | tr -d ' ')
# gzip -9 of an unoptimized .wasm takes about a second; skip it in the dev loop.
if [ -n "$OPTIMIZE" ]; then gz=0; else gz=$(gzip -9 -c "$WASM" | wc -c | tr -d ' '); fi
echo "Frontend built in ${seconds}s: $(basename "$WASM") $((bytes / 1024)) KB (gzip $((gz / 1024)) KB), WASI shim $SHIM_VERSION"
