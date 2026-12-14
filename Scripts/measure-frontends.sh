#!/bin/sh
# Measures the ElementaryCounter frontend in three variants (#10):
#   swift-full      Swift + ElementaryUI + WingsClient, full Swift SDK for WebAssembly (what the example ships)
#   swift-embedded  Swift + ElementaryUI counter without host calls, Embedded SDK (what Embedded would give)
#   js              the same counter in plain JavaScript (WebJS/)
# Size of everything the page loads (raw, gzip -9, brotli), startup (median of RUNS fresh apps, ms from
# navigation start until mounted). Build times: --build-times (cold builds take minutes).
#
#   Scripts/measure-frontends.sh [--build-times] [RUNS]
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
BUILD_TIMES=0
[ "${1:-}" = "--build-times" ] && { BUILD_TIMES=1; shift; }
RUNS=${1:-7}
VERSION=$(cat .swift-version)
EX="$ROOT/Examples/ElementaryCounter"
WEB="$EX/Host/Sources/ElementaryCounter/Web"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

size_of() { # dir → "raw gzip brotli" in bytes over all files
  raw=0; gz=0; br=0
  for f in $(find "$1" -type f ! -name '.gitignore' ! -name 'LICENSE*'); do
    raw=$((raw + $(wc -c < "$f")))
    gz=$((gz + $(gzip -9 -c "$f" | wc -c)))
    br=$((br + $(brotli -c -q 11 "$f" | wc -c)))
  done
  echo "$raw $gz $br"
}

startup() { # frontend env value → "appMedian appMin appMax readyMedian"
  (cd "$EX/Host" && swift build -q 2>/dev/null)
  results=""
  i=0
  while [ $i -lt "$RUNS" ]; do
    out=$(cd "$EX/Host" && COUNTER_FRONTEND="$1" WINGS_PAGE_TESTS=../PageBenchmarks swift run -q ElementaryCounter 2>&1 | grep '→' || true)
    results="$results$(echo "$out" | sed 's/^ *→ //')
"
    i=$((i + 1))
  done
  printf '%s' "$results" | python3 -c '
import sys, json, statistics
rows = [json.loads(l) for l in sys.stdin if l.strip()]
app = [r["appMs"] for r in rows]; ready = [r["readyMs"] for r in rows]
print(int(statistics.median(app)), min(app), max(app), int(statistics.median(ready))) if rows else print("n/a - - n/a")'
}

report() { # name dir frontend
  set -- "$1" "$2" "$3" $(size_of "$2")
  name=$1; frontend=$3; raw=$4; gz=$5; br=$6
  set -- $(startup "$frontend")
  printf '%-15s raw %7d KB   gzip %6d KB   brotli %6d KB   app start median %s ms (min %s, max %s)   navigation to ready median %s ms   (%s runs)\n' \
    "$name" $((raw / 1024)) $((gz / 1024)) $((br / 1024)) "$1" "$2" "$3" "$4" "$RUNS"
}

timed() { start=$(date +%s); "$@" >/dev/null 2>&1; echo $(( $(date +%s) - start )); }

# 1. Swift, full SDK (the example as shipped).
if [ $BUILD_TIMES = 1 ]; then
  rm -rf "$EX/Frontend/.build"
  echo "swift-full     cold build: $(timed Scripts/build-elementary-example.sh) s"
  touch "$EX/Frontend/Sources/CounterFrontend/main.swift"
  echo "swift-full     incremental build (main.swift touched): $(timed Scripts/build-elementary-example.sh) s"
else
  Scripts/build-elementary-example.sh >/dev/null 2>&1
fi
cp -R "$WEB" "$TMP/web-full"
report swift-full "$WEB" swift

# 2. Swift, Embedded reference: the counter without host calls (WingsClient needs the full SDK).
E2="$TMP/embedded"
mkdir -p "$E2/Sources/CounterFrontend"
cat > "$E2/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.4
import PackageDescription
let package = Package(
    name: "CounterFrontend",
    dependencies: [
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", from: "0.65.0"),
        .package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
    ],
    targets: [.executableTarget(name: "CounterFrontend", dependencies: [.product(name: "ElementaryUI", package: "elementary-ui")])]
)
MANIFEST
cat > "$E2/Sources/CounterFrontend/main.swift" <<'SWIFT'
import ElementaryUI

@View
struct Counter {
    @State var count = 0
    var body: some View {
        div {
            p(.id("count")) { "Count: \(count)" }
            button(.id("increment")) { "+1" }.onClick { count += 1 }
        }
    }
}

Application(Counter()).mount(in: .body)
SWIFT
cp "$EX/Frontend/Package.resolved" "$E2/" 2>/dev/null || true
rm -rf "$WEB/app"; mkdir -p "$WEB/app"
if [ $BUILD_TIMES = 1 ]; then
  echo "swift-embedded cold build: $(timed sh -c "cd '$E2' && swiftly run swift package --swift-sdk swift-${VERSION}-RELEASE_wasm-embedded --allow-writing-to-directory '$WEB/app' js -c release --output '$WEB/app'") s"
else
  (cd "$E2" && swiftly run swift package --swift-sdk "swift-${VERSION}-RELEASE_wasm-embedded" --allow-writing-to-directory "$WEB/app" js -c release --output "$WEB/app" >/dev/null 2>&1)
fi
# Same post-processing as the example build (vendored WASI shim, browser files only).
cp -R "$TMP/web-full/app/vendor" "$WEB/app/"
sed -i '' "s|from '@bjorn3/browser_wasi_shim'|from '../vendor/browser_wasi_shim/index.js'|" "$WEB/app/platforms/browser.js"
rm -f "$WEB/app"/*.d.ts "$WEB/app"/platforms/*.d.ts "$WEB/app/platforms/node.js" "$WEB/app/package.json"
report swift-embedded "$WEB" swift

# Put the shipped (full SDK) frontend back.
rm -rf "$WEB/app"; cp -R "$TMP/web-full/app" "$WEB/app"

# 3. Plain JavaScript.
[ $BUILD_TIMES = 1 ] && echo "js             build: none (files are served as written)"
report js "$EX/Host/Sources/ElementaryCounter/WebJS" js
