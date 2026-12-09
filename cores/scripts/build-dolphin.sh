#!/bin/bash
# build-dolphin.sh <out>: libretro's Dolphin (GameCube / Wii) for iOS, with the recipe from its own iOS workflow
set -euo pipefail
OUT="$1"; HERE="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$OUT"; W="$(mktemp -d)"; cd "$W"
git clone --depth 1 --recursive --shallow-submodules https://github.com/libretro/dolphin dolphin
cmake -S dolphin -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DIOS=ON \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_SYSTEM_PROCESSOR=arm64 \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DLIBRETRO=ON
cmake --build build -j4
find build -name '*libretro*' -maxdepth 3 | head
D=$(find build -name 'dolphin_libretro*.dylib' | head -1)
[ -n "$D" ] || { echo "no dolphin dylib was built"; exit 1; }
bash "$HERE/wrap.sh" "$W/$D" Dolphin "$OUT"
