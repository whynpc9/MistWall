#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
clang++ -std=c++17 -O3 -ffast-math Artwork/dusk.cpp -o "$tmp/scene"
"$tmp/scene" icon | ffmpeg -v error -y -f rawvideo -pix_fmt rgba -s 1024x1024 -i - -frames:v 1 "$tmp/icon.png"
setdir="$tmp/MistWall.iconset"
mkdir "$setdir"
for side in 16 32 128 256 512; do
  sips -z "$side" "$side" "$tmp/icon.png" --out "$setdir/icon_${side}x$side.png" >/dev/null
  sips -z "$((2*side))" "$((2*side))" "$tmp/icon.png" --out "$setdir/icon_${side}x${side}@2x.png" >/dev/null
done
iconutil -c icns "$setdir" -o Resources/MistWall.icns
"$tmp/scene" | ffmpeg -v error -y -f rawvideo -pix_fmt rgb24 -s 1920x1080 -r 24 -i - -vf 'scale=out_color_matrix=bt709,format=yuv420p' -colorspace bt709 -color_trc bt709 -color_primaries bt709 -c:v libx264 -threads 6 -crf 17 -movflags +faststart -an Resources/Dusk.mp4
