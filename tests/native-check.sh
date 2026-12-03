#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./build.sh
test_profile=$(mktemp -d /tmp/yapper-native-check.XXXXXX)
export YAPPER_DATA_DIR="$test_profile"
./build/Yapper.app/Contents/MacOS/Yapper --check
./build/Yapper.app/Contents/MacOS/Yapper --check
