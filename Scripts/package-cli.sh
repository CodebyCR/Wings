#!/bin/sh
# Builds the `wings` command line for this system as one file without extra libraries, packs it into
# dist/cli/ and tries the packed program. Homebrew, winget and apt install these archives; the workflow
# release.yml attaches them to a GitHub release.
#
#   Scripts/package-cli.sh
#
# macOS: universal (arm64 + x86_64). Linux and Windows: this machine's architecture, with the Swift runtime
# linked in. Linux programs need the glibc they were built with or newer, so CI builds on Debian 12.
# On Windows run it in Git Bash. More arguments for `swift build` (e.g. --scratch-path) are passed on.
set -eu
cd "$(dirname "$0")/.."
VERSION=$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' Sources/WingsCLI/WingsVersion.swift)
[ -n "$VERSION" ] || { echo "no version in WingsVersion.swift"; exit 1; }
OUT="$PWD/dist/cli"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT" "$TMP/try"

build() { swift build -c release --product wings "$@"; }
bin() { swift build -c release --show-bin-path "$@"; }

EXE=wings
FORMAT=tar.gz
case "$(uname -s)" in
  Darwin)
    PLATFORM=macos-universal
    # Copied after each build: both can end up in the same folder.
    for arch in arm64 x86_64; do
      build --arch $arch "$@"
      cp "$(bin --arch $arch "$@")/wings" "$TMP/wings-$arch"
    done ;;
  Linux)
    PLATFORM="linux-$(uname -m)"
    build --static-swift-stdlib -Xlinker -s "$@"
    BIN=$(bin --static-swift-stdlib "$@") ;;
  MINGW*|MSYS*|CYGWIN*)
    # PROCESSOR_ARCHITEW6432 is set when this shell itself is emulated.
    case "${PROCESSOR_ARCHITEW6432:-$PROCESSOR_ARCHITECTURE}" in ARM64) PLATFORM=windows-arm64 ;; *) PLATFORM=windows-x86_64 ;; esac
    EXE=wings.exe
    FORMAT=zip
    build --static-swift-stdlib "$@"
    BIN=$(cygpath -u "$(bin --static-swift-stdlib "$@")") ;;
  *) echo "unknown system: $(uname -s)"; exit 1 ;;
esac

NAME="wings-$VERSION-$PLATFORM"
FOLDER="$TMP/$NAME"
mkdir -p "$FOLDER/licenses"
if [ "$PLATFORM" = macos-universal ]; then
  lipo -create "$TMP/wings-arm64" "$TMP/wings-x86_64" -output "$FOLDER/wings"
  strip -x "$FOLDER/wings" 2>/dev/null
  codesign --force --sign - "$FOLDER/wings"
else
  cp "$BIN/$EXE" "$FOLDER/$EXE"
fi

# Wings' license and those of the packages linked into the program.
cp LICENSE "$FOLDER/LICENSE"
CHECKOUTS=$(swift package "$@" show-dependencies --format json | sed -n 's/.*"path" *: *"\(.*\)".*/\1/p' | sort -u)
echo "$CHECKOUTS" | while read -r path; do
  package=$(basename "$path")
  case "$package" in swift-syntax|swift-crypto|swift-asn1) ;; *) continue ;; esac
  for file in LICENSE.txt NOTICE.txt; do
    if [ -f "$path/$file" ]; then cp "$path/$file" "$FOLDER/licenses/$package-$file"; fi
  done
done
[ -f "$FOLDER/licenses/swift-syntax-LICENSE.txt" ] || { echo "swift-syntax's license is missing"; exit 1; }

ARCHIVE="$OUT/$NAME.$FORMAT"
rm -f "$ARCHIVE"
if [ "$FORMAT" = zip ]; then
  # Windows' own tar writes zip files; Git Bash has no zip.
  (cd "$TMP" && "$(cygpath -u "$SYSTEMROOT")/System32/tar.exe" -a -cf "$(cygpath -w "$ARCHIVE")" "$NAME")
  (cd "$TMP/try" && "$(cygpath -u "$SYSTEMROOT")/System32/tar.exe" -xf "$(cygpath -w "$ARCHIVE")")
else
  tar -czf "$ARCHIVE" -C "$TMP" "$NAME"
  tar -xzf "$ARCHIVE" -C "$TMP/try"
fi

# The packed program, far from the build folder: right version, no Swift libraries, and everything
# `wings new` writes is inside it.
TRY="$TMP/try/$NAME/$EXE"
case "$PLATFORM" in
  linux-*) if ldd "$TRY" | grep -E 'libswift|libFoundation|not found'; then echo "not self-contained"; exit 1; fi ;;
  windows-*) if objdump -p "$TRY" | grep -i 'DLL Name' | grep -iE 'swift|Foundation|dispatch|BlocksRuntime'; then echo "not self-contained"; exit 1; fi ;;
esac
[ "$("$TRY" version | tr -d '\r')" = "$("$TRY" --version | tr -d '\r')" ]
"$TRY" version | grep -qF "$VERSION" || { echo "wrong version: $("$TRY" version)"; exit 1; }
"$TRY" new Probe --in "$TMP/try" >/dev/null
cmp "$TMP/try/Probe/Tests/Frontend/wings-mocks.js" JavaScript/wings-mocks.js
cmp "$TMP/try/Probe/Tests/Frontend/wings-mocks.d.ts" JavaScript/wings-mocks.d.ts
echo "$ARCHIVE ($(($(wc -c < "$ARCHIVE") / 1024)) KB)"
