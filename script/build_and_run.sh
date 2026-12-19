#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source script/toolchain.sh
source script/version.sh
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
bin_dir="$(xcrun swift build -c "$config" --show-bin-path)"
binary="$bin_dir/$name"
rm -rf "$bundle/Contents/Resources/Metadata.appintents"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp -f "$binary" "$bundle/Contents/MacOS/$name"
cp Resources/Dusk.mp4 Resources/MistWall.icns "$bundle/Contents/Resources/"

for language in en zh-Hans; do
  mkdir -p "$bundle/Contents/Resources/$language.lproj"
  cp "Resources/$language.lproj/"*.strings "$bundle/Contents/Resources/$language.lproj/"
done

# SwiftPM puts each package's resources in its own bundle next to the binary (KubaiIcons' icon
# data, for one). Bundle.module finds them through Bundle.main, so they have to travel along.
find "$bundle/Contents/Resources" -maxdepth 1 -name '*.bundle' -exec rm -rf {} +
for resource_bundle in "$bin_dir"/*.bundle; do
  [[ -d "$resource_bundle" && "$resource_bundle" != *Tests.bundle ]] || continue
  cp -R "$resource_bundle" "$bundle/Contents/Resources/"
done

# Extract AppIntents & Focus Filter metadata so macOS Shortcuts, Siri, and Focus Settings discover MistWall intents.
intents_tmp="$(mktemp -d)"
trap 'rm -rf "$intents_tmp"' EXIT
cat > "$intents_tmp/protocols.json" <<'JSON'
["AppIntent","AppEntity","TransientEntity","AppEnum","AppShortcutsProvider","AppIntentsPackage","DynamicOptionsProvider","SetFocusFilterIntent","FocusFilterIntent","PersistedProperty","TypeDisplayRepresentable","_AssistantIntentsProvider"]
JSON
python3 - "$PWD/Sources/MistWall" "$intents_tmp" <<'PY'
import glob, json, os, sys
src_dir, out_dir = sys.argv[1], sys.argv[2]
files = sorted(glob.glob(os.path.join(src_dir, "*.swift")))
ofm = {"": {}}
consts = []
for f in files:
    cv = os.path.join(out_dir, os.path.basename(f) + ".swiftconstvalues")
    ofm[f] = {"const-values": cv}
    consts.append(cv)
with open(os.path.join(out_dir, "ofm.json"), "w") as fp: json.dump(ofm, fp)
with open(os.path.join(out_dir, "sources.txt"), "w") as fp: fp.write("\n".join(files) + "\n")
with open(os.path.join(out_dir, "consts.txt"), "w") as fp: fp.write("\n".join(consts) + "\n")
PY
sdk_root="$(xcrun --sdk macosx --show-sdk-path)"
toolchain_dir="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
xcode_build_ver="$(xcodebuild -version | awk '/Build version/{print $3}')"
swift_sources=()
while IFS= read -r src_file; do
  swift_sources+=("$src_file")
done < "$intents_tmp/sources.txt"
# SwiftPM places modules in Modules/ with Xcode 26 and beside the binary with Xcode 27.
xcrun swiftc -typecheck "${swift_sources[@]}" \
  -module-name "$name" \
  -sdk "$sdk_root" \
  -target arm64-apple-macos26.0 \
  -swift-version 6 \
  -I "$bin_dir/Modules" \
  -I "$bin_dir" \
  -emit-const-values \
  -output-file-map "$intents_tmp/ofm.json" \
  -Xfrontend -const-gather-protocols-file -Xfrontend "$intents_tmp/protocols.json"
xcrun appintentsmetadataprocessor \
  --output "$bundle/Contents/Resources" \
  --toolchain-dir "$toolchain_dir" \
  --module-name "$name" \
  --sdk-root "$sdk_root" \
  --xcode-version "$xcode_build_ver" \
  --platform-family macOS \
  --deployment-target 26.0 \
  --target-triple arm64-apple-macos26.0 \
  --binary-file "$binary" \
  --bundle-identifier local.MistWall \
  --source-file-list "$intents_tmp/sources.txt" \
  --swift-const-vals-list "$intents_tmp/consts.txt" \
  --compile-time-extraction \
  --deployment-aware-processing
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.MistWall</string>
  <key>CFBundleName</key><string>MistWall</string>
  <key>CFBundleDisplayName</key><string>MistWall</string>
  <key>CFBundleExecutable</key><string>MistWall</string>
  <key>CFBundleIconFile</key><string>MistWall.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>$build_number</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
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
