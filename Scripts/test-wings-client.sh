#!/bin/sh
# Runs WingsClient's tests in WebAssembly under Node (full Swift SDK for WebAssembly, .swift-version).
#
# `swift package js test` would run `npm install` inside SwiftPM's plugin sandbox, which blocks the
# network. So: build only (the plugin writes package.json, then fails at npm), install the WASI shim
# here, build again (now it finds node_modules), run the generated runner with swift-testing.
set -eu
cd "$(dirname "$0")/.."
VERSION=$(cat .swift-version)
SDK="swift-${VERSION}-RELEASE_wasm"
cd WingsClient
OUT=.build/plugins/PackageToJS/outputs/PackageTests

build() { swiftly run swift package --swift-sdk "$SDK" js test --build-only; }
if ! build >/dev/null 2>&1; then
  [ -f "$OUT/package.json" ] || { build; exit 1; }   # a real build error: show it
  (cd "$OUT" && npm install --no-fund --no-audit --silent)
  build
fi
node "$OUT/bin/test.js" -- --testing-library swift-testing
