#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=dist/site
mkdir -p "$out"
cp site/{index.html,style.css,icon.png} docs/{panel,panel.zh-CN}.png "$out/"
for image in panel panel.zh-CN; do
  cwebp -quiet -q 92 "$out/$image.png" -o "$out/$image.webp"
done
ffmpeg -loglevel error -y -i Resources/Dusk.mp4 -vf 'scale=1280:720,fps=18' \
  -an -c:v libx264 -crf 26 -movflags +faststart "$out/dusk-preview.mp4"
ffmpeg -loglevel error -y -i Resources/Dusk.mp4 -frames:v 1 -q:v 3 "$out/dusk.jpg"
