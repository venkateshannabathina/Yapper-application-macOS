#!/bin/sh
# Builds Yapper, then checks that its store survives a restart: two processes, one isolated,
# throwaway profile. dev.sh picks the signing certificate, so this works on a fresh clone.
set -eu
cd "$(dirname "$0")/.."
./dev.sh build
exec ./dev.sh check
