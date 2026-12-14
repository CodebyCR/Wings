#!/bin/sh
# Page specs on Linux: the demo app under a virtual display (Xvfb), in the Linux image.
#   Scripts/linux/run.sh Scripts/linux/page-tests.sh                       # all of Tests/PageSpecs
#   Scripts/linux/run.sh Scripts/linux/page-tests.sh Tests/PageSpecs/bridge.js
set -eu
swift build --product WingsDemo
# Containers have no user namespaces for WebKit's bubblewrap sandbox, and no GPU.
export WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1
export LIBGL_ALWAYS_SOFTWARE=1
export GDK_BACKEND=x11
export GTK_A11Y=${GTK_A11Y:-none} # no accessibility bus in containers
if [ $# -gt 0 ]; then export WINGS_PAGE_TESTS="$*"; else export WINGS_SELFTEST=1; fi
exec xvfb-run -a -s "-screen 0 1280x1024x24" dbus-run-session -- .build/debug/WingsDemo
