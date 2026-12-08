#!/bin/bash
set -euo pipefail
OUT="$1"; HERE="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$OUT"; W="$(mktemp -d)"; cd "$W"
git clone --depth 1 https://github.com/libretro/QuickNES_Core quicknes
( cd quicknes && make -j4 platform=ios-arm64 )
bash "$HERE/wrap.sh" "$W/quicknes/quicknes_libretro_ios.dylib" QuickNES "$OUT"
