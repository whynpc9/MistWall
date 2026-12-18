# 0.1 Single-Display & Simulated Quad-Stream Baseline

English | [简体中文](performance.zh-CN.md)

For follow-up multi-monitor measurements, see [0.2 Four External Displays & Five-Display Benchmark](multi-display.md).

Measured on 2026-12-18 on macOS 26.6.2, Apple M4 Max (40-core GPU), AC power, single built-in 3456 × 2234 display (1728 × 1117 logical points), Release `arm64` build. CPU percentage is normalized to 100% per logical core; physical memory is the process `phys_footprint`. All figures reflect this specific measurement session and will vary with source media, system load, and displays.

## Everyday Usage

The [full app sample](measurements/app.txt) was taken after importing and switching videos and closing the control panel, playing the bundled 1920 × 1080, 24 fps silent looping H.264 wallpaper. Sampled every 10 seconds for 180.1 seconds total.

| Metric | Measured Value |
| --- | ---: |
| Main process average CPU | 1.794% |
| Main process physical memory (start → end) | 46.81 → 43.63 MiB |
| Process disk writes during sampling | 0 KiB |
| Interrupt wakeups per second | 60.71 |

This sampling window does not include transient spikes from opening the control panel or generating economy proxies. Generating a proxy performs a one-time decode and encode pass, temporarily increasing memory and compute usage. These numbers do not represent whole-machine power draw.

## Render Core Comparison

The standalone `PlaybackProbe` binary runs the exact same `DesktopPlayer` used by the main app. Each run waits for the first frame, verifies visibility and active playback, and warms up for 2 seconds. CPU is computed from process user + system time delta divided by wall-clock elapsed time. Physical memory is recorded at the end of the playback segment. After a 5-second pause, playback resumes and timeline progression is verified. Each row is a single run.

| Input & Playback Mode | Duration | Playing CPU | Paused CPU | Playing Memory |
| --- | ---: | ---: | ---: | ---: |
| [Single 1080p60 H.264](measurements/single-original.txt) | 31 s | 2.919% | 0.017% | 14.8 MiB |
| [Same source, 1080p20 HEVC proxy](measurements/single-economy.txt) | 31 s | 1.496% | 0.022% | 16.6 MiB |
| [Quad 4K60 HEVC](measurements/four-original.txt) | 35 s | 13.391% | 0.030% | 25.1 MiB |
| [Quad 1080p20 HEVC proxy](measurements/four-economy.txt) | 35 s | 5.017% | 0.025% | 23.0 MiB |

- The single-stream test uses a 10-second sample clip bundled locally with Dynamic Wallpaper 24.9 strictly as a local input file. The original app was not running, and no direct app-to-app delta was measured. Neither this repository nor the app bundle contains its assets or code.
- The quad-stream stress test derives four distinct hue-shifted files of different durations (8, 9, 10, and 11 seconds) from the bundled original video. Because the source is 24 fps, the 4K60 stress files contain duplicated frames and do not represent all high-motion, high-bitrate, or HDR content. The built-in display is divided into four quadrants, each with its own window, player queue, and looper; each stream crosses 3 to 4 loop boundaries.
- The [original isolation test](measurements/isolation-original.txt) and [proxy isolation test](measurements/isolation-economy.txt) add a single-stream pause check: while only stream #2 is paused, the other three advance by roughly 2 seconds over a 2-second interval.
- The [occlusion test](measurements/occlusion.txt) covers the entire wallpaper with an opaque window above the desktop layer: CPU drops from 1.502% during playback to 0.027% when fully occluded, holding steady at 3.175 s for 3 consecutive seconds before resuming once uncovered.
- These figures exclude `WindowServer`, system decode services, GPU, media engines, external display pipelines, and total system power. Hardware decode support was confirmed by codec capability rather than verified per session; timeline advancement does not guarantee zero dropped frames. Real multi-monitor comparisons are covered in the 0.2 benchmark.

## Reproduction

Launch MistWall, apply the bundled wallpaper, close the control panel, and run from the repository root:

```sh
source script/toolchain.sh
xcrun swift script/measure.swift "$(pgrep -x MistWall)" 18
```

Quit MistWall and any other dynamic wallpaper apps so test windows are not occluded. The following commands play temporary videos on the desktop layer and exit automatically; generated test media and raw reports are written under `.build/`:

```sh
./script/probe.sh cover 13
sample="/Applications/Dynamic Wallpaper.app/Contents/Resources/1_154884390000161.mp4"
./script/probe.sh original 31 "$sample"
./script/probe.sh economy 31 "$sample"
./script/stress.sh 35
```

You can also pass absolute paths to four real video files into `probe.sh`. At the end of a quad-stream run, stream #2 is paused individually to verify that the other three keep advancing.

## External Display Checklist

1. Confirm extended desktop mode, assign distinct videos per display, and verify desktop icon clicks, negative-coordinate displays, mixed scale factors, and display rotations.
2. Occlude each display in turn with an opaque fullscreen window and confirm only the covered stream pauses. Compare `WindowServer`, `VTDecoderXPCService`, and main-process metrics across all-visible, partially visible, and fully occluded states.
3. Change the primary display, rearrange layout, unplug/replug a monitor, and test lid close/wake to verify assignment persistence, pause rules, and scaling. Observe memory and energy behavior across long loops and repeated clip switches.

## Functional Verification

Both Debug and Release builds passed all 13 Swift Testing cases (at v0.1), covering display rearrangement and removal, stacked pause reasons, configuration persistence, cache eviction, invalid inputs, resolution/frame-rate calculation, audio track stripping, and rotated video export. The automated five-display topology models the built-in display plus four simulated external displays.

On-device verification in the native control panel confirmed video import, scaling mode switching, per-display and global pause/resume, economy proxy export, switching back to originals, and restoring the bundled sample. Playback continues after closing the control panel, and assignments restore across restarts. Two captures of the app's own wallpaper window taken ~2 seconds apart both measured 3456 × 2234 with visible pixel changes. Control panel thumbnails are static previews and do not spawn a second continuous playback pipeline.

Menu bar actions (pause, resume, and show panel) were exercised via Accessibility and cross-checked in app logs. System hit-testing at the status icon center did not conclusively identify the app, so synthetic mouse clicks were skipped; if menu bar space is constrained, reopening `MistWall.app` brings the control panel back.
