#!/bin/sh
# Compares the Markdown Viewer's JavaScript page with its Swift page (#75): size of what the page loads,
# start until the first document shows, and time to show a changed document. Release build, median of RUNS apps.
#
#   Scripts/build-wasm-frontend.sh viewer && Scripts/measure-viewer.sh [RUNS]
set -eu
cd "$(dirname "$0")/../Examples/MarkdownViewer"
RUNS=${1:-9}
swift build -q -c release
APP="$(swift build -c release --show-bin-path)/MarkdownViewer"

for page in js swift; do
  dir=Sources/MarkdownViewer/Frontend
  [ $page = swift ] && dir=Sources/MarkdownViewer/FrontendSwift
  raw=0; gz=0
  for f in $(find "$dir" -type f ! -name '.gitignore' ! -name 'LICENSE*' ! -name '*.d.ts'); do
    raw=$((raw + $(wc -c < "$f"))); gz=$((gz + $(gzip -9 -c "$f" | wc -c)))
  done
  i=0; results=""
  while [ $i -lt "$RUNS" ]; do
    results="$results$(VIEWER_FRONTEND=$page WINGS_PAGE_TESTS=Tests/PageBenchmarks "$APP" 2>&1 | sed -n 's/^ *→ //p')
"
    i=$((i + 1))
  done
  printf '%s' "$results" | python3 -c '
import json, statistics, sys
rows = [json.loads(line) for line in sys.stdin if line.strip()]
if not rows: sys.exit("no results")
median = lambda key: statistics.median(row[key] for row in rows)
print("%-6s %6.0f KB (gzip %4.0f KB)   first document %3.0f ms   update: 20 sections %5.1f ms, 1000 sections (%d KB) %5.1f ms   (%d runs)" % (
    sys.argv[1], int(sys.argv[2]) / 1024, int(sys.argv[3]) / 1024, median("startupMs"),
    median("update20Ms"), rows[0]["kilobytes"], median("update1000Ms"), len(rows)))
' "$page" "$raw" "$gz"
done
