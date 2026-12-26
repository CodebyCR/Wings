#!/bin/sh
# Builds the Swift frontend of Examples/ElementaryCounter (#7); see build-wasm-frontend.sh.
exec "$(dirname "$0")/build-wasm-frontend.sh" counter
