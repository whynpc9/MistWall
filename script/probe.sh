#!/bin/bash
# Usage: ./script/probe.sh [original|economy|cover] [seconds] [one or four local videos]
set -euo pipefail
cd "$(dirname "$0")/.."
source script/toolchain.sh
mode=${1:-original}
seconds=${2:-15}
if [[ $# -gt 0 ]]; then shift; fi
if [[ $# -gt 0 ]]; then shift; fi
if [[ $# == 0 ]]; then set -- "$PWD/Resources/Dusk.mp4"; fi
[[ $# == 1 || $# == 4 ]] && [[ "$mode" =~ ^(original|economy|cover)$ && "$seconds" =~ ^[1-9][0-9]*$ ]] || exit 2
paths=()
for file in "$@"; do paths+=("$(realpath "$file")"); done
xcrun swift build -c release --product PlaybackProbe
app="$PWD/.build/PlaybackProbe.app"
mkdir -p "$app/Contents/MacOS"
cp "$(xcrun swift build -c release --show-bin-path)/PlaybackProbe" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.MistWall.Probe</string>
<key>CFBundleExecutable</key><string>PlaybackProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
tmp=$(mktemp -d "$PWD/.build/metrics.XXXXXX")
log="$tmp/report.txt"
echo "$log"
/usr/bin/open -g -n -W "$app" --args "$log" "$seconds" "$mode" "${paths[@]}"
cat "$log"
grep -q '^DONE' "$log" && ! grep -q '^FAIL' "$log" || exit 1
