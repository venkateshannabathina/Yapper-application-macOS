#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./build.sh
test_profile=$(mktemp -d /tmp/flowdesk-native-check.XXXXXX)
export FLOWDESK_DATA_DIR="$test_profile"
./build/Yapper.app/Contents/MacOS/Yapper --check
./build/Yapper.app/Contents/MacOS/Yapper --check
