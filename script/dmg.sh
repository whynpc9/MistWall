#!/bin/bash
# Package a freshly built Release app, then inspect the copy users will receive.
set -euo pipefail
cd "$(dirname "$0")/.."
source script/version.sh
file="MistWall-$version-arm64.dmg"
tmp="$(mktemp -d)"
mount="$tmp/mount"
cleanup() {
  if [[ -d "$mount/MistWall.app" ]]; then
    hdiutil detach "$mount" || return 1
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/image" "$mount"
ditto dist/MistWall.app "$tmp/image/MistWall.app"
ln -s /Applications "$tmp/image/Applications"
cp LICENSE "$tmp/image/LICENSE.txt"
cp .build/checkouts/kubai-icons-swift/LICENSE "$tmp/image/KubaiIcons-LICENSE.txt"
hdiutil create -volname MistWall -srcfolder "$tmp/image" -fs HFS+ -format UDZO "$tmp/$file"
hdiutil verify "$tmp/$file"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$tmp/$file"
app="$mount/MistWall.app"
codesign --verify --deep --strict "$app"
[[ "$(lipo -archs "$app/Contents/MacOS/MistWall")" == arm64 ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" == "$build_number" ]]
[[ "$(readlink "$mount/Applications")" == /Applications ]]
for resource in Dusk.mp4 MistWall.icns Metadata.appintents/extract.actionsdata \
    KubaiIcons_KubaiIcons.bundle/line.json.deflate \
    MistWall_WallpaperCore.bundle/{en,zh-hans}.lproj/Localizable.strings \
    {en,zh-Hans}.lproj/{AppShortcuts,InfoPlist,Localizable}.strings; do
  [[ -s "$app/Contents/Resources/$resource" ]] || { echo "Missing $resource" >&2; exit 1; }
done
hdiutil detach "$mount"
mv "$tmp/$file" dist/
cd dist
shasum -a 256 "$file" > "$file.sha256"
shasum -a 256 -c "$file.sha256"
