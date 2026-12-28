#!/bin/zsh
# Runs a command in the Linux image (Scripts/linux/Dockerfile) with Apple `container`: the repo at /src, and
# .build-linux mounted over /src/.build, so plain `swift build` works and the macOS .build stays untouched.
# Builds the image on first use.
#   Scripts/linux/run.sh swift test
#   Scripts/linux/run.sh Scripts/linux/page-tests.sh          # page specs under Xvfb
set -euo pipefail
repo=${0:A:h:h:h}
cache=${WINGS_LINUX_BUILD:-$repo/.build-linux}
mkdir -p "$cache"
container system status >/dev/null 2>&1 || container system start --enable-kernel-install
container image inspect wings-linux:latest >/dev/null 2>&1 \
    || container build -t wings-linux:latest -f "$repo/Scripts/linux/Dockerfile" "$repo/Scripts/linux"
# --init: xvfb-run as process 1 can wait forever for the signal that its display is ready.
exec container run --init --rm --cpus 8 --memory 12G -v "$repo":/src -v "$cache":/src/.build -w /src \
    wings-linux:latest "$@"
