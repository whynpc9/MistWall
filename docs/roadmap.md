# MistWall (岚映) Optimization & Feature Roadmap

English | [简体中文](roadmap.zh-CN.md)

This roadmap is grounded in research across the open-source macOS dynamic wallpaper ecosystem (drawing selectively from **MIT-licensed** designs while strictly isolating GPL-3.0 and unlicensed code) and on-device five-display benchmark baselines. MistWall's core principles remain unchanged: **local videos, independent per-display playback and recovery, reversible original/economy proxy switching, never mutating the system static wallpaper by default, and proving low overhead with reproducible on-device measurements.**

## Licensing & Reference Boundaries

- **Project License**: MIT (see root [LICENSE](../LICENSE)).
- **Code Isolation Boundary**: GPL-3.0 projects (Desktop Video Wallpaper, WallpaperMachine, MirageWallpaper, Open Wallpaper Engine) and projects without a confirmed license (Loopwall) are treated strictly as black-box product references—no source code is inspected or reused.
- **MIT Design Inspirations**:
  - **Lively (MIT)**: `BookmarkData` file move tracking, missing-source relinking, and Light/Dark appearance pair switching (deliberately omitting its collision-prone `desktopImageURL` Space detection).
  - **Muralume (MIT)**: Decoupling the media metadata catalog from per-display configuration, crossfade transitions, and clear media spec readouts.
  - **WallFlow (MIT)**: Tiered frame-rate/quality ceilings, `AppIntents` (Shortcuts / Siri / Focus automation), and strictly opt-in static frame synchronization.
  - **CineWall (MIT)**: Zero-copy reference self-healing across external drive mount and unmount events.
  - **SakuraWallpaper (MIT)**: Local folder rotation and independent per-display vs. grouped multi-display sync modes.
  - **OpenWallpaperMac (MIT)**: Playback cost grading hints on import and deduplicated proxy cache sharing across displays.
  - **Phosphene / Driftwood (MIT)**: Tracked in a separate "system wallpaper pipeline" bucket during peer benchmarks (aggregating `WallpaperAgent` and extension processes), without introducing private `WallpaperExtensionKit` dependencies into MistWall's default path.

## Four-Phase Execution Plan

### Phase 1 (P0): Performance Core Hardening, External Storage / File Resilience & Diagnostics

1. **Eliminate Hibernation Frame-Grab Decode Spikes**: Skip `AVAssetImageGenerator` snapshots and clear static bitmaps during lock screen, sleep, or session switch-out; reuse cached poster thumbnails on desktop and full-screen occlusion hibernation to combine zero decoder spikes with black-free Mission Control and Space transitions.
2. **Same-Source Proxy Deduplication & Reference Counting**: Share a single encode task and `.mov` proxy file when multiple displays choose the same source and preset, reclaiming files safely via global reference counting.
3. **Background Adaptive Occlusion Detection**: Move `CGWindowListCopyWindowInfo` and the `O(N log N)` scanline area union off the main thread, apply adaptive `1.5s → 6.0s` backoff using HID idle time and window layout hashes, and short-circuit displays whose `NSWindow.occlusionState` is invisible.
4. **Three-Tier Proxy Presets & HDR Tone Mapping**: Provide Saver / Balanced / Sharp offline HEVC presets; write explicit Rec.709 color properties when converting HDR (BT.2020 PQ/HLG) sources to SDR proxies; cache control panel first-frame posters on disk.
5. **Bookmark Tracking, External Volume Recovery & Diagnostics HUD**: Automatically follow moved files, fall back to local proxies when an external drive is offline and recover on remount, relink missing sources in one click, compare original vs. proxy specs and file sizes, and render a live per-display FPS/latency diagnostics overlay.

### Phase 2 (P1): Decoupled Media Catalog, Lightweight Rotation & Multi-Display Sync

1. **Decoupled Config & Seamless Migration**: Split `MediaCatalog` (media pool, Favorites, Recents, shared proxies) from `DisplayBindings` (per-display rules) with 100% backward compatibility for `v0.1/v0.2` `settings.json`.
2. **Lightweight Local Organization**: Quick switching via Recents and Favorites, plus folder/Favorites rotation (sequential/shuffle, timed or wake-triggered, with optional `0.4s` crossfade).
3. **Independent vs. Linked Modes & Enhanced Menu Bar**: Support independent per-display rotation alongside grouped multi-display sync; expand the status bar menu with per-display status, single-screen pause/next, global quality switching, and optional silent launch at login.

### Phase 3 (P2): Light/Dark Appearance Pairs & Native Automation (AppIntents)

1. **Light/Dark Appearance Video Pairs**: Bind separate Light and Dark videos per display with smooth automatic transitions when macOS appearance changes.
2. **Shortcuts / Siri / Focus Filter Integration**: Expose switch wallpaper, next wallpaper, pause/resume, and economy mode actions via Apple's public `AppIntents` framework, pairing with macOS Focus modes as a clean alternative to fragile private Space APIs.

### Phase 4 (P3): Optional Static Frame Sync & Standardized Peer Benchmarking

1. **Optional Mission Control Static Frame Sync**: Strictly off by default; clearly warns that enabling it updates the system static wallpaper and backs up the original wallpaper path for one-click restoration.
2. **Standardized Benchmark Runner**: Ship `script/benchmark_peers.py` to uniformly measure main process, `VTDecoderXPCService`, `WindowServer`, system pipeline processes (`WallpaperAgent` / `WallpaperVideoExtension`), and optional `powermetrics` whole-system power.
