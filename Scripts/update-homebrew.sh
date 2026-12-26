#!/bin/sh
# Points the Homebrew formula in a checkout of CodebyCR/homebrew-tap to a published release: new version in
# the addresses, checksums from the release's SHA256SUMS. Changes the file only; commit and push it yourself.
#
#   Scripts/update-homebrew.sh 0.1.2 ../homebrew-tap
set -eu
[ $# = 2 ] || { echo "usage: $0 <version> <checkout of homebrew-tap>" >&2; exit 2; }
SUMS=$(curl -fsSL "https://github.com/CodebyCR/Wings/releases/download/$1/SHA256SUMS")
printf '%s\n' "$SUMS" | python3 -c '
import re, sys
version, path = sys.argv[1:]
sums = {name: digest for digest, name in (line.split() for line in sys.stdin if line.strip())}
text = open(path).read()
def point(match):
    name = "wings-%s-%s.tar.gz" % (version, match["platform"])
    if name not in sums: sys.exit("%s is not in the release" % name)
    return "%s/%s/%s\"%s\"%s\"" % (match["base"], version, name, re.sub(r"version \"[\d.]+\"", "version \"%s\"" % version, match["between"]), sums[name])
text, count = re.subn(
    r"(?P<base>https://\S+/releases/download)/[^/\s]+/wings-[\d.]+-(?P<platform>[\w-]+)\.tar\.gz\"(?P<between>\s+(?:version \"[\d.]+\"[^\n]*\s+)?sha256 )\"[0-9a-f]{64}\"",
    point, text)
if count != 3: sys.exit("expected 3 downloads in the formula, found %d" % count)
open(path, "w").write(text)
' "$1" "$2/Formula/wings.rb"
echo "Formula/wings.rb now installs $1"
