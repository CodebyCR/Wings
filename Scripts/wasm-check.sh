#!/bin/sh
# Checks the Swift→Wasm toolchain (#6): builds Examples/WasmProbe with the Swift SDK for WebAssembly
# and runs it under Node's WASI runtime.
#
#   Scripts/wasm-check.sh            # use what is installed, explain what's missing
#   Scripts/wasm-check.sh --install  # install the toolchain (swiftly) and the SDK first (CI)
#
# Wasm needs the swift.org toolchain in .swift-version (via swiftly), not Xcode's Swift: the SDK must
# match the compiler exactly. The host app itself keeps building with whatever `swift` is on PATH.
set -eu
cd "$(dirname "$0")/.."

VERSION=$(cat .swift-version)
SDK="swift-${VERSION}-RELEASE_wasm"
. Scripts/wasm-sdk.env
case "$WASM_SDK_URL" in
  *"swift-${VERSION}-RELEASE"*) ;;
  *) echo "Scripts/wasm-sdk.env doesn't match .swift-version ($VERSION)" >&2; exit 1 ;;
esac

command -v swiftly >/dev/null || { echo "swiftly is missing: brew install swiftly && swiftly init" >&2; exit 1; }
command -v node >/dev/null || { echo "node is missing (needed for the WASI runtime)" >&2; exit 1; }

if [ "${1:-}" = "--install" ]; then
  swiftly install "$VERSION" --assume-yes
  if ! swiftly run swift sdk list | grep -qx "$SDK"; then
    swiftly run swift sdk install "$WASM_SDK_URL" --checksum "$WASM_SDK_CHECKSUM"
  fi
fi

# `swiftly run` picks the toolchain from .swift-version.
swiftly run swift --version 2>&1 | grep -q "swift-${VERSION}-RELEASE" || {
  echo "Swift $VERSION (swift.org) is not installed: swiftly install $VERSION  (or run with --install)" >&2; exit 1; }
swiftly run swift sdk list | grep -qx "$SDK" || {
  echo "Swift SDK $SDK is missing: swiftly run swift sdk install $WASM_SDK_URL --checksum $WASM_SDK_CHECKSUM" >&2; exit 1; }

cd Examples/WasmProbe
start=$(date +%s)
swiftly run swift build -c release --swift-sdk "$SDK" -Xswiftc -gnone -Xlinker --strip-all
seconds=$(( $(date +%s) - start ))
WASM=.build/release/WasmProbe.wasm
bytes=$(wc -c < "$WASM" | tr -d ' ')
gz=$(gzip -9 -c "$WASM" | wc -c | tr -d ' ')

node --no-warnings ../../Scripts/run-wasi.mjs "$WASM" | tee .build/wasm-probe-output.txt
grep -q "WASM PROBE OK" .build/wasm-probe-output.txt || { echo "Wasm probe didn't finish" >&2; exit 1; }
echo "Wasm check OK: Swift $VERSION, $SDK, $((bytes / 1024)) KB (gzip $((gz / 1024)) KB), build ${seconds}s"
