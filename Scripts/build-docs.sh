#!/bin/sh
# Builds the documentation website (DocC: Sources/Wings/Wings.docc and the API comments) into .build/docs.
# macOS only: uses Xcode's docc, so the package needs no DocC plugin. Warnings (broken links) fail the build.
#
#   Scripts/build-docs.sh             # for https://codebycr.github.io/Wings/
#   Scripts/build-docs.sh --preview   # for http://localhost:8000/documentation/wings/, and serves it
set -eu
cd "$(dirname "$0")/.."
OUT=.build/docs
BUILD=.build/docs-build
# Inside the build folder: Swift writes the symbol graphs only when it compiles, so they must live as long as the build.
GRAPHS=$BUILD/symbol-graphs
BASE=Wings
[ "${1:-}" = "--preview" ] && BASE=/

rm -rf "$OUT" "$GRAPHS/wings"
mkdir -p "$GRAPHS/wings"
# Its own build folder: the flags would make the next normal build start over.
swift build --scratch-path "$BUILD" --target Wings \
  -Xswiftc -emit-symbol-graph -Xswiftc -emit-symbol-graph-dir -Xswiftc "$PWD/$GRAPHS"
# Only Wings' own module; the shared one is part of its API but has no pages of its own.
cp "$GRAPHS/Wings.symbols.json" "$GRAPHS/wings/"
cp "$GRAPHS"/Wings@*.symbols.json "$GRAPHS/wings/" 2>/dev/null || true
xcrun docc convert Sources/Wings/Wings.docc --additional-symbol-graph-dir "$GRAPHS/wings" --output-path "$OUT" \
  --fallback-display-name Wings --fallback-bundle-identifier io.github.codebycr.wings \
  --transform-for-static-hosting --hosting-base-path "$BASE" --warnings-as-errors
# The start page is the module's page.
cat > "$OUT/index.html" <<'HTML'
<!doctype html>
<meta charset="utf-8">
<title>Wings</title>
<meta http-equiv="refresh" content="0; url=documentation/wings/">
<a href="documentation/wings/">Wings documentation</a>
HTML
echo "docs: $OUT"
if [ "$BASE" = / ]; then exec python3 -m http.server 8000 --bind 127.0.0.1 --directory "$OUT"; fi
