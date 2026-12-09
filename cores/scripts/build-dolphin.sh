#!/bin/bash
# build-dolphin.sh <out>: ArmPlay's Dolphin core (github.com/holmwy123/armplay-dolphin-ios, libretro's Dolphin changed to run without JIT),
# built there; this only fetches the finished dylib and wraps it as a framework
set -euo pipefail
OUT="$1"; HERE="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$OUT"; W="$(mktemp -d)"
curl -fL --retry 3 -o "$W/dolphin_libretro_ios.dylib" "https://github.com/holmwy123/armplay-dolphin-ios/releases/download/ios-latest/dolphin_libretro_ios.dylib"
bash "$HERE/wrap.sh" "$W/dolphin_libretro_ios.dylib" Dolphin "$OUT"
