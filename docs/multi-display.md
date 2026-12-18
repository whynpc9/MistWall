# 0.2 Four External Displays & Five-Display Benchmark

English | [简体中文](multi-display.zh-CN.md)

Measured on 2026-12-18 on Apple M4 Max, macOS 26.6.2, AC power, extended desktop with the built-in display as primary. Testing did not modify macOS display configuration, static wallpapers, or source video files. Personal source videos, static images, display hardware identifiers, and local settings remain strictly on-device and are excluded from the repository and release packages.

## Display Layout & Media

| Panel # | Relative Position | Logical Origin (Bottom-Left) | Backing Pixels | Source Video | Economy Proxy |
| --- | --- | --- | --- | --- | --- |
| 1 | Top right, Built-in | (0, 0) | 3456 × 2234 | 3840 × 2160, 60 fps | 1920 × 1080, 20 fps |
| 2 | Below #3, GoBiggeR | (−3840, −1043) | 3840 × 2160 | 3840 × 2160, 30 fps | 1920 × 1080, 15 fps |
| 3 | Top row, 2nd from left, DELL | (−3840, 37) | 3840 × 2160 | 2874 × 1616, 30 fps | 1920 × 1078, 15 fps |
| 4 | Top row, 3rd from left, DELL | (−1920, 37) | 1920 × 1080 | 1920 × 1080, 60 fps | 1920 × 1080, 20 fps |
| 5 | Top left, DELL | (−5760, 37) | 1920 × 1080 | 1920 × 1080, ~30 fps | 1920 × 1080, ~15 fps |

All four external displays run at 1920 × 1080 logical points. Backing pixel dimensions are reported by macOS without inferring physical panel specs. Five static wallpaper names each uniquely matched an MP4 in the specified folder; center-cropped and downscaled to the static image aspect ratio, the first frames achieved SSIM scores of 0.845–0.994. Matching is a one-time local setup; subsequent launches restore saved bindings without rescanning video directories.

## Performance Methodology & Results

Release build with the control panel closed. Each run waited for the first frame and warmed up for ~8 seconds, followed by 10-second sampling intervals. The 4-display runs kept the built-in display window open but manually paused while all four external displays played. Automatic occlusion pause was temporarily disabled for the 4- and 5-display comparisons so everyday windows would not alter active stream counts. The all-paused 5-display run serves as a floor baseline. All five HEVC proxies (~86 MiB total) were exported beforehand so no transcoding occurred during sampling.

Main process CPU equals `(user + system time delta) / elapsed time`, where 100% equals one logical core. Physical memory uses end-of-sample `phys_footprint` (distinct from RSS). The VT column sums all `VTDecoderXPCService` instances on the machine, and `WindowServer` handles the entire desktop, so both include activity from other apps. These numbers should not be interpreted as whole-system power draw, GPU utilization, or a direct comparison against Dynamic Wallpaper.

| Scenario | Seconds | Main Process CPU | Physical Memory | VT CPU | WindowServer CPU |
| --- | ---: | ---: | ---: | ---: | ---: |
| [All displays paused](measurements/displays/paused.txt) | 30.0 | 0.137% | 26.41 MiB | 0.00% | 26.48% |
| [4 external displays only · Original](measurements/displays/raw4.txt) | 80.0 | 7.965% | 39.38 MiB | 7.92% | 59.92% |
| [4 external displays only · Proxy](measurements/displays/eco4.txt) | 80.0 | 4.144% | 27.30 MiB | 3.74% | 37.83% |
| [5 displays · Original](measurements/displays/raw5.txt) | 80.0 | 11.430% | 47.14 MiB | 11.74% | 68.16% |
| [5 displays · Proxy](measurements/displays/eco5.txt) | 80.0 | 5.584% | 28.38 MiB | 4.88% | 63.25% |
| [5 displays · Proxy + auto occlusion pause](measurements/displays/daily.txt) | 50.0 | 4.866% | 29.42 MiB | 4.77% | 61.49% |

Main process CPU dropped by ~48% across the four external displays, and ~51% with the built-in display playing as well. Originals run at 30 or 60 fps whereas proxies run at 15 or 20 fps, so perceived motion smoothness and large-screen crispness trade off accordingly. In the all-paused run, the second and third 10-second intervals measured 0.01% and 0.00% main-process CPU. In the final run with occlusion pause re-enabled, four streams played initially, the fifth resumed mid-run, and occlusion paused a stream again near the end. Each row is a single sample on an active desktop where `WindowServer` fluctuates noticeably; treat these figures as practical estimates rather than guarantees of zero frame drops or whole-machine power savings.

## Interaction & Reconnection Verification

- All five wallpaper windows sit on the desktop level with frames matching macOS display coordinates. Clicking display #3 in the arrangement map and dragging it onto #4 verified the swap both in the UI and on disk; dragging it back restored the exact prior five-display bindings.
- Swapping displays #1 and #2 via the menu and swapping back verified display-to-video mapping. Batch switching to proxies set `useProxy = true` on all five bindings, and switching back reset all five to `false`. Triggering **Identify** displayed five temporary numbered HUD badges simultaneously and dismissed them automatically.
- Stable hardware identifiers migrate and link legacy UUID bindings. The three identical Dell models each reported distinct serial numbers, while the portable display reported none; when a serial number is absent, a unique model ID serves as fallback, and collisions fall back to the system UUID with a conflict logged. Two identical displays lacking unique identifiers that are never connected simultaneously cannot be disambiguated by software alone.
- Settings are stored under the user's Application Support directory. Disconnecting a display releases only its player and window without deleting bindings or cached proxies. Swaps persist both bindings atomically to disk, moving videos and proxies with the player while keeping scaling mode and manual pause state anchored to the display.

The [live integration test](measurements/displays/reconciliation.txt) ran against these five connected displays and five local files, verifying per-display window bounds, playback clock progression, identify badge appearance/dismissal, player instance reuse on swap, pause/scaling preservation, cache ownership, recovery after disconnecting one or all external displays, reloading saved settings, and batch toggling between proxies and originals. Display disconnection and reconnection were exercised by injecting modified display sets into the app while physical cables remained attached; physical hot-plugging, dock resets, and OS-level hardware ID reassignment were not tested directly.

## Re-Running Benchmarks

Launch MistWall, close the control panel, select originals or proxies, and configure pause options as desired. Both samplers log main-process and system CPU to plain text without capturing desktop content:

```sh
source script/toolchain.sh
xcrun swift script/measure.swift "$(pgrep -x MistWall)" 8 &
python3 script/measure_displays.py 80
wait
```

Standard `xcrun swift test` skips the live multi-display test below. With at least two displays connected and local videos assigned to each, quit MistWall and run the following. The test briefly opens real desktop windows, flashes display numbers, and swaps videos using temporary settings and temporary proxies without changing system display settings:

```sh
source script/toolchain.sh
MISTWALL_LIVE_TEST=1 xcrun swift test -c release --filter connectedPlaybackAndReconciliation
```
