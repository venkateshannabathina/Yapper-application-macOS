#!/bin/sh
set -eu
cd "$(dirname "$0")"
# Launch the included signed build without recompiling or changing its identity.
if [ ! -x "$PWD/build/Yapper.app/Contents/MacOS/Yapper" ]; then ./build.sh; fi
open "$PWD/build/Yapper.app"
