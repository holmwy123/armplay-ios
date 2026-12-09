#!/bin/bash
# build-libretro.sh <out> <git repo> <sub folder or .> <makefile> <FrameworkName> [extra make args...]
# builds a libretro core with its own makefile for iOS, then wraps it as a framework
set -euo pipefail
OUT="$1"; REPO="$2"; SUB="$3"; MK="$4"; NAME="$5"; shift 5
HERE="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$OUT"; W="$(mktemp -d)"; cd "$W"
git clone --depth 1 "$REPO" src
( cd "src/$SUB" && make -f "$MK" -j4 platform=ios-arm64 "$@" )
D=$(find src -name '*_libretro_ios.dylib' | head -1)
[ -n "$D" ] || D=$(find src -name '*_libretro*.dylib' | head -1)
[ -n "$D" ] || { echo "no dylib was built for $NAME"; exit 1; }
bash "$HERE/wrap.sh" "$W/$D" "$NAME" "$OUT"
