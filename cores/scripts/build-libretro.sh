#!/bin/bash
# build-libretro.sh <out> <git repo> <sub folder or .> <makefile> <FrameworkName> [extra make args...]
# builds a libretro core with its own makefile for iOS, then wraps it as a framework
set -euo pipefail
OUT="$1"; REPO="$2"; SUB="$3"; MK="$4"; NAME="$5"; shift 5
HERE="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$OUT"; W="$(mktemp -d)"; cd "$W"
if [ -n "${RECURSE:-}" ]; then git clone --depth 1 --recursive --shallow-submodules "$REPO" src; else git clone --depth 1 "$REPO" src; fi
# PRE: a command run in the source folder before the build (to patch what the iOS SDK no longer accepts)
[ -z "${PRE:-}" ] || ( cd src && eval "$PRE" )
( cd "src/$SUB" && make -f "$MK" -j4 platform=ios-arm64 "$@" )
D=$(find src -name '*_libretro_ios.dylib' | head -1)
[ -n "$D" ] || D=$(find src -name '*_libretro*.dylib' | head -1)
[ -n "$D" ] || { echo "no dylib was built for $NAME"; exit 1; }
bash "$HERE/wrap.sh" "$W/$D" "$NAME" "$OUT"
