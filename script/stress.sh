#!/bin/bash
# Produce four distinct 4K/60 HEVC sources from the original demo, without redistributing third-party clips.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/stress
for i in 0 1 2 3; do
  file=".build/stress/scene-$i.mp4"
  [[ ! -f "$file" ]] || continue
  ffmpeg -loglevel error -y -i Resources/Dusk.mp4 -vf "hue=h=$((i*82)),scale=3840:2160,fps=60" -t "$((8+i))" \
    -an -c:v hevc_videotoolbox -tag:v hvc1 -b:v 12M -pix_fmt yuv420p ".build/stress/tmp-$i.mp4"
  mv ".build/stress/tmp-$i.mp4" "$file"
done
./script/probe.sh original "${1:-30}" .build/stress/scene-*.mp4
./script/probe.sh economy "${1:-30}" .build/stress/scene-*.mp4
