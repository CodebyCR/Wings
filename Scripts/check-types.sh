#!/bin/sh
# Checks the generated TypeScript types (#12):
#  1. the examples' committed wings.d.ts are up to date with their shared modules,
#  2. the fixture (Tests/TypeScriptFixtures) generates types that pass the type tests in
#     Tools/typecheck/notes.type-test.ts (correct use compiles, mistakes are caught),
#  3. the examples' JavaScript frontends (app.js) type-check against their wings.d.ts.
#
#   Scripts/check-types.sh            # check
#   Scripts/check-types.sh --update   # rewrite the examples' wings.d.ts first
set -eu
cd "$(dirname "$0")/.."
EXAMPLE_TYPES=Examples/ElementaryCounter/Host/Sources/ElementaryCounter/WebJS/wings.d.ts
VIEWER=Examples/MarkdownViewer/Sources
VIEWER_TYPES=$VIEWER/MarkdownViewer/Frontend/wings.d.ts
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

swift build -q --product wings-typegen
TYPEGEN="$(swift build --show-bin-path)/wings-typegen"

if [ "${1:-}" = "--update" ]; then
  "$TYPEGEN" Examples/ElementaryCounter/Shared/Sources/CounterShared --module CounterShared --output "$EXAMPLE_TYPES"
  "$TYPEGEN" "$VIEWER/MarkdownViewerShared" --module MarkdownViewerShared --output "$VIEWER_TYPES"
fi
"$TYPEGEN" Examples/ElementaryCounter/Shared/Sources/CounterShared --module CounterShared --output "$TMP/example.d.ts" >/dev/null
"$TYPEGEN" "$VIEWER/MarkdownViewerShared" --module MarkdownViewerShared --output "$TMP/viewer.d.ts" >/dev/null
if ! diff -u "$EXAMPLE_TYPES" "$TMP/example.d.ts" || ! diff -u "$VIEWER_TYPES" "$TMP/viewer.d.ts"; then
  echo "An example's wings.d.ts is out of date: run Scripts/check-types.sh --update" >&2
  exit 1
fi

mkdir -p Tools/typecheck/generated
"$TYPEGEN" Tests/TypeScriptFixtures/NotesShared --module NotesShared --output Tools/typecheck/generated/notes.d.ts
# The plugin types extend the wings.d.ts next to them.
mkdir -p Tools/typecheck/generated/plugins
cp Tools/typecheck/generated/notes.d.ts Tools/typecheck/generated/plugins/wings.d.ts
cp JavaScript/wings-plugins.d.ts Tools/typecheck/generated/plugins/

cd Tools/typecheck
[ -d node_modules/typescript ] || npm install --no-fund --no-audit --silent
npx --no-install tsc --version
npx --no-install tsc -p tsconfig.json
npx --no-install tsc -p tsconfig.plugins.json
npx --no-install tsc -p tsconfig.example.json
npx --no-install tsc -p tsconfig.viewer.json
echo "Types OK: examples up to date, fixture and plugin type tests pass, both examples' app.js type-check."
