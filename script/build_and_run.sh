#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source script/toolchain.sh
mode="${1:-run}"
name=MistWall
bundle="$PWD/dist/$name.app"
case "$mode" in
  run|--debug|--telemetry|--logs|--verify|--build) ;;
  *) echo "usage: $0 [--build|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac
# Stop only the previous build inside this checkout.
if [[ "$mode" != --build ]]; then
  for pid in $(pgrep -x "$name" || true); do
    if [[ "$(ps -p "$pid" -o comm=)" == "$bundle/Contents/MacOS/$name" ]]; then
      kill "$pid" || true
    fi
  done
fi
config=release
if [[ "$mode" == --debug ]]; then config=debug; fi
xcrun swift build -c "$config" --product "$name"
binary="$(xcrun swift build -c "$config" --show-bin-path)/$name"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp -f "$binary" "$bundle/Contents/MacOS/$name"
cp Resources/Dusk.mp4 Resources/MistWall.icns "$bundle/Contents/Resources/"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.MistWall</string>
  <key>CFBundleName</key><string>MistWall</string>
  <key>CFBundleDisplayName</key><string>岚映 MistWall</string>
  <key>CFBundleExecutable</key><string>MistWall</string>
  <key>CFBundleIconFile</key><string>MistWall.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
case "$mode" in
  --build) echo "$bundle"; exit 0 ;;
  --debug) exec xcrun lldb -- "$bundle/Contents/MacOS/$name" ;;
esac
/usr/bin/open -n "$bundle"
case "$mode" in
  --logs) /usr/bin/log stream --info --style compact --predicate 'process == "MistWall"' ;;
  --telemetry) /usr/bin/log stream --info --style compact --predicate 'subsystem == "local.MistWall"' ;;
  --verify) sleep 2; pgrep -x "$name";;
esac
