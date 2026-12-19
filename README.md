# MistWall (岚映)

English | [简体中文](README.zh-CN.md)

[Website](https://whynpc9.github.io/MistWall/) · [Download the latest DMG](https://github.com/whynpc9/MistWall/releases/latest) · [Release guide](docs/releasing.md)

Requires Apple Silicon and macOS 26 or later. Open the DMG and drag MistWall to Applications. The current build is ad hoc signed and has not been notarized by Apple. macOS may block the first launch.

A measurable, controllable, low-overhead local video wallpaper app built for Apple Silicon (benchmarked on M4 Max). Written in Swift 6 with AppKit, SwiftUI, AVFoundation, and AppIntents, targeting macOS 26 natively on `arm64` under the MIT License. Zero runtime FFmpeg dependency, no online catalog, no accounts, and no persistent privileged helper daemon.

MistWall follows your macOS language preferences by default. Open the gear in the sidebar and choose **Settings → Language** to switch between **System Default**, **简体中文**, and **English**. Changes take effect immediately and persist across launches. Shortcuts, Focus, and system controls use the language set by macOS.

![MistWall with five simulated displays, four playing and one paused](docs/panel.png)

*Current native panel with a simulated five-display layout and sample videos.*

In our [five-display benchmark (0.2, M4 Max)](docs/multi-display.md), economy copies reduced average main-process CPU from 11.43% to 5.58% with all five displays playing. Copies ran at 15–20 fps versus 30–60 fps for the originals.

## Key Features

1. **Per-Display Local Playback & Non-Intrusive Defaults**: Assign independent videos, pause states, and scaling modes (Fill / Fit / Stretch) to each extended display. By default, MistWall places non-activating desktop overlay windows **without modifying your system static wallpaper** and without requesting Screen Recording or Accessibility permissions; quitting the app immediately reveals your original system wallpaper.
2. **Three-Tier Reversible Economy Proxies & Deduplicated Sharing**: Generate offline hardware-encoded HEVC economy proxies without B-frames and with a low DPB footprint (`Saver` 1080p · 15 fps / `Balanced` 1080p · 20–24 fps / `Sharp` 1440p · 24–30 fps), with HDR-to-Rec.709 tone mapping. Original files remain untouched, and you can switch back or purge proxies individually at any time. When multiple displays select the same source and preset, they share a single encode job and one cached proxy file.
3. **Self-Healing File Tracking & External Drive Fallback**: Uses macOS Bookmarks to automatically follow videos moved or renamed on the same volume. When an external drive is unmounted, MistWall falls back to the local economy proxy if available and automatically restores the original when the drive remounts; missing originals can also be relinked in one click.
4. **Lightweight Organization, Multi-Display Sync & Light/Dark Pairs**: Includes Favorites and Recents, automatic rotation from a local folder or Favorites (sequential/shuffle, timed or wake-triggered, with smooth crossfade transitions), three multi-display sync modes (**Independent / Linked Advance / Shared Clip**), and per-display Light/Dark appearance video pairs that switch automatically with macOS appearance.
5. **Permission-Free Occlusion Pause & Zero-Bitmap Sleep Hibernation**: Detects fullscreen, maximized, and tiled window occlusion using a scanline geometry pass, pausing individual displays and releasing decoders and `IOSurface` pools after a grace delay. Skips freeze-frame bitmap capture during sleep, lock screen, or invisible fullscreen Spaces to eliminate decode and disk spikes on lid close.
6. **Shortcuts, Siri & Focus Filter Automation**: Built-in `AppIntents` and `SetFocusFilterIntent` let you configure macOS Shortcuts or **System Settings → Focus** to automatically pause wallpapers or prefer economy proxies during Work, Gaming, or Presentation Focus modes, restoring automatically when Focus ends.
7. **Optional Mission Control Static Frame Sync**: Off by default. When enabled, MistWall backs up your original system wallpaper and sets the video's first frame as the static desktop image so Mission Control thumbnails stay aligned (not a dynamic lock screen). Turning the toggle off or resetting a display immediately restores the backed-up static wallpaper.

## Multi-Display Controls & Diagnostics

When two or more displays are connected, the top of the panel renders a proportional display arrangement map (the primary display is marked with a white top bar):

- Click **Identify** (`识别`) to briefly flash numbered badges on every screen; click **Diagnostics HUD** (`诊断浮层`) to overlay live resolution, hardware binding key, playback mode (Original / Proxy / Offline Fallback), codec and measured render FPS, pause/hibernation state, and first-frame/wake latency in the top-left corner of each display.
- Drag a display tile onto another to atomically swap wallpapers (videos, Light/Dark bindings, and proxies move together while scaling mode and manual pause state stay on each display).
- The menu bar item provides one-click Next Wallpaper, global and per-display pause/resume, per-display economy proxy switching, and optional silent launch at login via `SMAppService`.

## Build, Test & Standardized Peer Benchmarking

Use Xcode 26.2 or a compatible newer release. Release packaging has been verified on macOS 26.6.2 with Xcode 26.2 and macOS 27.0.1 with Xcode 27.3. The scripts leave the global `xcode-select` setting unchanged.

```sh
# Build the Release app bundle and run verification (automatically extracts Metadata.appintents)
./script/build_and_run.sh --verify
# Build dist/MistWall.app only
./script/build_and_run.sh --build
# Run the full automated unit test suite
source script/toolchain.sh
xcrun swift test
```

On-device performance sampling and cross-app peer benchmarking (supports overlay peers `mistwall` / `lively` / `muralume` / `wallflow` as well as system wallpaper pipeline peer `phosphene`, aggregating `VTDecoderXPCService`, `WindowServer`, and system pipeline `WallpaperAgent` process groups):

```sh
python3 script/benchmark_peers.py mistwall --duration 60 --interval 10
```

See the [Optimization Roadmap](docs/roadmap.md), [Five-Display Benchmarks & Reconnection Verification](docs/multi-display.md), and [Single-Display & Simulated Quad-Stream Baseline](docs/performance.md).

## Acknowledgments & Open-Source References

MistWall's own code is written from scratch in Swift 6 under the MIT License (see [LICENSE](LICENSE)), with no GPL code. It ships a single third-party dependency, also MIT:

- [Kubai Icons](https://github.com/kubai087/kubai-icons) (consumed as the [`KubaiIcons` Swift package](https://github.com/kubai087/kubai-icons-swift)): the control panel's icon set, 1,400+ line icons that animate on hover and on state changes. MistWall uses the line style only, which SwiftUI draws natively, so the package's JavaScriptCore motion path for layered icons is never loaded. The icons and the Swift package are MIT (`licenses/LICENSE-ICONS` upstream); the icon-drawing agent skill in the same repository is source-available and is not used here.

For product ideas and engineering trade-offs, thanks to the following **MIT-licensed** open-source projects in the macOS video wallpaper space:

- [Lively](https://github.com/harshabala/lively): Bookmark-based file move tracking, missing-asset relinking UX, and Light/Dark appearance video pair binding.
- [Muralume](https://github.com/MisakiHCL/Muralume): Decoupled media metadata catalog vs. per-display assignments, crossfade transitions, and shared/independent playback queues.
- [WallFlow](https://github.com/ritulsingh/WallFlow): Tiered frame-rate ceilings, `AppIntents` Shortcuts / Siri automation, and opt-in static frame synchronization.
- [CineWall](https://github.com/svkrvavilla/CineWall): Zero-copy reference recovery across external volume mount and unmount cycles.
- [SakuraWallpaper](https://github.com/yueseqaz/SakuraWallpaper): Independent per-display vs. grouped multi-display rotation modes.
- [OpenWallpaperMac](https://github.com/MozeeB/OpenWallpaperMac): Playback cost hints on import and shared proxy caching across displays using the same source.
- [Phosphene](https://github.com/kageroumado/phosphene) & [Driftwood](https://github.com/iamEvanYT/driftwood): Independent references for the system wallpaper extension pipeline, informing how our benchmark script aggregates `WallpaperAgent` and extension process groups.
