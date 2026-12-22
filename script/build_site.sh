#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=dist/site
rm -rf "$out"
mkdir -p "$out/scenes"
cp -R site/. docs/{panel,panel.zh-CN}.png "$out/"
for image in panel panel.zh-CN; do
  cwebp -quiet -q 92 "$out/$image.png" -o "$out/$image.webp"
done

# Every video is rendered here from Artwork and Resources. None of them live in git.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 Artwork/scenes.py "$out/scenes"
"${CXX:-c++}" -std=c++17 -O3 -ffast-math -w Artwork/dusk.cpp -o "$tmp/scene"
for hour in day night; do
  "$tmp/scene" "$hour" | ffmpeg -loglevel error -y -f rawvideo -pix_fmt rgb24 -s 1920x1080 -r 24 -i - \
    -vf 'scale=1600:900:out_color_matrix=bt709,format=yuv420p' -an -c:v libx264 -preset slow -crf 27 \
    -colorspace bt709 -color_trc bt709 -color_primaries bt709 -movflags +faststart "$out/scenes/$hour.mp4"
done
ffmpeg -loglevel error -y -i Resources/Dusk.mp4 -vf 'scale=960:540,fps=18' \
  -an -c:v libx264 -crf 26 -movflags +faststart "$out/scenes/dusk.mp4"
for scene in day night dusk; do
  ffmpeg -loglevel error -y -i "$out/scenes/$scene.mp4" -frames:v 1 -q:v 4 "$out/scenes/$scene.jpg"
done
