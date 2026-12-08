#!/bin/bash
set -euo pipefail
OUT="$1"; HERE="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$OUT"; W="$(mktemp -d)"; cd "$W"
git clone --depth 1 https://github.com/libretro/mgba mgba
cmake -S mgba -B build -G "Unix Makefiles" \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_LIBRETRO=ON -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF -DBUILD_GLES3=OFF \
  -DBUILD_PERF=OFF -DBUILD_TEST=OFF -DBUILD_SUITE=OFF -DBUILD_EXAMPLE=OFF -DBUILD_HEADLESS=OFF -DBUILD_UPDATER=OFF \
  -DUSE_FFMPEG=OFF -DUSE_PNG=OFF -DUSE_LIBZIP=OFF -DUSE_SQLITE3=OFF -DUSE_ELF=OFF -DUSE_DISCORD_RPC=OFF -DUSE_EDITLINE=OFF \
  -DENABLE_SCRIPTING=OFF -DUSE_DEBUGGERS=OFF -DUSE_GDB_STUB=OFF -DUSE_EPOXY=OFF
cmake --build build -j4
find build -name '*libretro*' | head
D=$(find build -name 'mgba_libretro*.dylib' | head -1)
[ -n "$D" ] || { echo "no mgba dylib was built"; exit 1; }
bash "$HERE/wrap.sh" "$W/$D" mGBA "$OUT"
