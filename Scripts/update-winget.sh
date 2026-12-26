#!/bin/sh
# Points the winget manifests in Packaging/winget to a published release: version, addresses, checksum, date.
# Then test and submit them (docs/RELEASING.md).
#
#   Scripts/update-winget.sh 0.1.2
set -eu
[ $# = 1 ] || { echo "usage: $0 <version>" >&2; exit 2; }
cd "$(dirname "$0")/../Packaging/winget"
SUMS=$(curl -fsSL "https://github.com/CodebyCR/Wings/releases/download/$1/SHA256SUMS")
SUM=$(printf '%s\n' "$SUMS" | awk -v name="wings-$1-windows-x86_64.zip" '$2 == name { print toupper($1) }')
[ -n "$SUM" ] || { echo "release $1 has no Windows program" >&2; exit 1; }
DATE=$(curl -fsSL "https://api.github.com/repos/CodebyCR/Wings/releases/tags/$1" | sed -n 's/.*"published_at": *"\([0-9-]*\)T.*/\1/p')
[ -n "$DATE" ] || { echo "release $1 has no date" >&2; exit 1; }
OLD=$(sed -n 's/^PackageVersion: //p' CodebyCR.Wings.yaml)
OLD=$(printf '%s' "$OLD" | sed 's/\./\\./g')
for file in *.yaml; do
  sed -e "s/^PackageVersion: .*/PackageVersion: $1/" -e "s/^ReleaseDate: .*/ReleaseDate: $DATE/" \
    -e "s/InstallerSha256: .*/InstallerSha256: $SUM/" -e "s/wings-$OLD-windows/wings-$1-windows/" \
    -e "s#/releases/download/$OLD/#/releases/download/$1/#" -e "s#/releases/tag/$OLD\$#/releases/tag/$1#" \
    "$file" > "$file.new"
  mv "$file.new" "$file"
done
echo "Packaging/winget now installs $1"
