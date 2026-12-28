#!/bin/sh
# Page specs of the examples on Linux, under a virtual display (Xvfb), in the Linux image. The pages written in Swift
# have to be built first (Scripts/build-wasm-frontend.sh counter|viewer|fractals); WebAssembly runs everywhere, so
# a page built on macOS will do.
#   Scripts/linux/run.sh Scripts/linux/example-page-tests.sh counter|viewer|viewer-js|fractals
set -eu
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
case "${1:-}" in
  counter)   cd Examples/ElementaryCounter/Host; app=ElementaryCounter; export WINGS_PAGE_TESTS=../PageSpecs ;;
  viewer)    cd Examples/MarkdownViewer; app=MarkdownViewer; export WINGS_SELFTEST=1 VIEWER_FRONTEND=swift ;;
  viewer-js) cd Examples/MarkdownViewer; app=MarkdownViewer; export WINGS_SELFTEST=1 ;;
  fractals)  cd Examples/Fractals; app=Fractals; export WINGS_SELFTEST=1 ;;
  *) echo "usage: $0 counter|viewer|viewer-js|fractals" >&2; exit 2 ;;
esac
# In the repository's build folder, which run.sh keeps apart from the one on macOS; the examples' own .build is shared.
BUILD="$ROOT/.build/examples/$app"
swift build --scratch-path "$BUILD" --product "$app"
# Containers have no user namespaces for WebKit's bubblewrap sandbox, no GPU and no accessibility bus.
export WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1 LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11 GTK_A11Y="${GTK_A11Y:-none}"
exec xvfb-run -a -s "-screen 0 1280x1024x24" dbus-run-session -- "$BUILD/debug/$app"
