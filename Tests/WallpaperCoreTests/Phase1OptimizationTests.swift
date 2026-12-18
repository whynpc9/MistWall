import AppKit
import AVFoundation
import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

private let sampleVideo = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Resources/Dusk.mp4")

private let portraitFixture: URL = {
    Bundle.module.url(forResource: "Portrait", withExtension: "mp4", subdirectory: "Fixtures")!
}()

private func makeScratch() -> SettingsFiles {
    SettingsFiles(root: FileManager.default.temporaryDirectory.appending(path: "MistWallPhase1-\(UUID().uuidString)"))
}

@Test func economyPresetsScaleDimensionsAndFrameRates() {
    let bounds4K = CGRect(x: 0, y: 0, width: 3840, height: 2160)
    let saver = RenderPlan(bounds: bounds4K, transform: .identity, fps: 60, preset: .saver)
    #expect(saver.size == CGSize(width: 1920, height: 1080))
    #expect(abs(saver.targetFPS - 15) < 0.05)
    #expect(saver.targetBitRate <= 2_600_000)

    let balanced = RenderPlan(bounds: bounds4K, transform: .identity, fps: 60, preset: .balanced)
    #expect(balanced.size == CGSize(width: 1920, height: 1080))
    #expect(abs(balanced.targetFPS - 20) < 0.05)
    #expect(balanced.targetBitRate == 3_500_000)

    let sharp = RenderPlan(bounds: bounds4K, transform: .identity, fps: 60, preset: .sharp)
    #expect(sharp.size == CGSize(width: 2560, height: 1440))
    #expect(abs(sharp.targetFPS - 30) < 0.05)
    #expect(sharp.targetBitRate <= 7_500_000 && sharp.targetBitRate > balanced.targetBitRate)
}

@Test func playbackGradeAndProxyEstimatesReflectSourceSpecs() {
    let lowCost = MovieInfo(size: CGSize(width: 1920, height: 1080), fps: 24,
                            codec: kCMVideoCodecType_HEVC, duration: 10, hasAudio: false,
                            fileSize: 8_000_000, isHDR: false)
    #expect(lowCost.grade == .direct)
    #expect(!lowCost.needsProxy(for: .balanced))
    #expect(lowCost.needsProxy(for: .saver))

    let hdr1080 = MovieInfo(size: CGSize(width: 1920, height: 1080), fps: 24,
                            codec: kCMVideoCodecType_HEVC, duration: 10, hasAudio: false,
                            fileSize: 20_000_000, isHDR: true)
    #expect(hdr1080.grade == .recommendProxy)
    #expect(hdr1080.needsProxy)
    let est = hdr1080.estimateProxy(for: .balanced)
    #expect(est.size == CGSize(width: 1920, height: 1080))
    #expect(est.estimatedBytes > 500_000 && est.estimatedBytes < 10_000_000)
}

@Test func bookmarkHealsMovedFileAndOfflineVolumeFallsBackToProxy() throws {
    let files = makeScratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)

    let origURL = files.root.appending(path: "OriginalName.mp4")
    try FileManager.default.copyItem(at: sampleVideo, to: origURL)
    let bookmark = try #require(Source.makeBookmark(for: origURL))

    // Move & rename the file on the same volume.
    let subfolder = files.root.appending(path: "MovedFolder", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
    let movedURL = subfolder.appending(path: "RenamedClip.mp4")
    try FileManager.default.moveItem(at: origURL, to: movedURL)

    var healedAssignment = Assignment(source: .file(origURL), bookmark: bookmark)
    let healedTarget = files.resolveTarget(&healedAssignment)
    #expect(healedTarget.sourceAvailable)
    #expect(healedTarget.healedSource)
    #expect(healedAssignment.source.url.standardizedFileURL == movedURL.standardizedFileURL)

    // Unmounted external volume with a valid local proxy falls back gracefully without flipping `useProxy`.
    let offlineURL = URL(filePath: "/Volumes/MistWallUnmountedTestDrive_991/4KOcean.mp4")
    let proxyID = UUID()
    try FileManager.default.copyItem(at: portraitFixture, to: files.copyURL(proxyID))

    var offlineWithProxy = Assignment(source: .file(offlineURL), proxy: proxyID, useProxy: false)
    let fallback = files.resolveTarget(&offlineWithProxy)
    #expect(!fallback.sourceAvailable)
    #expect(fallback.usingOfflineProxyFallback)
    #expect(fallback.playbackURL == files.copyURL(proxyID))
    #expect(fallback.missingReason == .volumeOffline("MistWallUnmountedTestDrive_991"))
    #expect(offlineWithProxy.useProxy == false)

    // Unmounted external volume without any local proxy reports offline volume cleanly.
    var offlineNoProxy = Assignment(source: .file(offlineURL))
    let offlineResult = files.resolveTarget(&offlineNoProxy)
    #expect(!offlineResult.sourceAvailable)
    #expect(!offlineResult.usingOfflineProxyFallback)
    #expect(offlineResult.missingReason == .volumeOffline("MistWallUnmountedTestDrive_991"))
}

@Test @MainActor func sameSourceSharesSingleProxyAndReferenceCountsCleanup() async throws {
    let files = makeScratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)

    let localClip = files.root.appending(path: "SharedInput.mp4")
    try FileManager.default.copyItem(at: portraitFixture, to: localClip)

    let controller = WallController(files: files)
    defer { controller.stop() }
    let monitors = [
        Monitor(id: "s1", name: "Screen 1", frame: CGRect(x: 0, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 640, height: 360), builtIn: true, isMain: true),
        Monitor(id: "s2", name: "Screen 2", frame: CGRect(x: 320, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 640, height: 360), builtIn: false)
    ]
    controller.sync(monitors)

    let slot1 = controller.slots[0]
    let slot2 = controller.slots[1]
    slot1.select(.file(localClip))
    slot2.select(.file(localClip))
    for _ in 0..<100 where (slot1.loading || slot2.loading || slot1.player?.ready != true || slot2.player?.ready != true) {
        try await Task.sleep(for: .milliseconds(30))
    }
    try #require(slot1.player?.ready == true && slot2.player?.ready == true)

    // Trigger economy on both slots simultaneously: must deduplicate to a single proxy file.
    #expect(!slot1.playingProxy)
    slot1.useEconomy(true)
    slot2.useEconomy(true)
    for _ in 0..<150 where (slot1.loading || slot2.loading || slot1.progress != nil || slot2.progress != nil) {
        try await Task.sleep(for: .milliseconds(40))
    }

    let id1 = try #require(slot1.assignment?.proxy)
    let id2 = try #require(slot2.assignment?.proxy)
    #expect(id1 == id2)
    #expect(slot1.playingProxy && slot2.playingProxy)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(id1).path))

    let movFiles = try FileManager.default.contentsOfDirectory(at: files.copies, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "mov" }
    #expect(movFiles.count == 1)

    // A cached copy can be ready without being the current playback source.
    slot1.useEconomy(false)
    for _ in 0..<100 where slot1.loading || slot1.playingProxy {
        try await Task.sleep(for: .milliseconds(30))
    }
    #expect(slot1.activeProxyID == id1)
    #expect(!slot1.playingProxy && slot2.playingProxy)

    // Clearing Slot 1 must NOT delete the shared .mov while Slot 2 still uses it.
    slot1.clear()
    #expect(FileManager.default.fileExists(atPath: files.copyURL(id1).path))

    // Clearing Slot 2 drops reference count to zero and deletes the .mov file.
    slot2.clear()
    #expect(!FileManager.default.fileExists(atPath: files.copyURL(id1).path))
    #expect(controller.copiesBytes == 0)
}

@Test @MainActor func sleepHibernationSkipsFreezeBitmapAndRecordsWakeLatency() async throws {
    let movie = try await Movie(url: sampleVideo)
    let player = DesktopPlayer(movie: movie, frame: CGRect(x: 0, y: 0, width: 320, height: 180), sizing: .fill)
    defer { player.stop() }
    player.hibernationDelay = .milliseconds(150)

    var policy = PlaybackPolicy()
    policy.pauseWhenCovered = false
    player.configure(policy, paused: false)
    for _ in 0..<80 where !player.ready {
        try await Task.sleep(for: .milliseconds(40))
    }
    try #require(player.ready)
    #expect(player.firstFrameLatencyMs != nil)

    // Enter system sleep pause: must hibernate without retaining any freeze bitmap.
    policy.sleeping = true
    player.configure(policy, paused: false)
    #expect(player.reason == .sleep)
    for _ in 0..<40 where !player.isHibernated {
        try await Task.sleep(for: .milliseconds(40))
    }
    #expect(player.isHibernated)
    #expect(!player.hasFreezeBackdrop)

    // Wake back up and confirm wake latency is recorded.
    policy.sleeping = false
    player.configure(policy, paused: false)
    for _ in 0..<80 where (player.isHibernated || !player.playing) {
        try await Task.sleep(for: .milliseconds(40))
    }
    #expect(!player.isHibernated)
    #expect(player.playing)
    #expect(player.lastWakeLatencyMs != nil)
}

@Test @MainActor func fullOcclusionKeepsPosterBackdropAndSleepWakeRestoresIt() async throws {
    let movie = try await Movie(url: sampleVideo)
    let frame = CGRect(x: 40, y: 40, width: 320, height: 180)
    let player = DesktopPlayer(movie: movie, frame: frame, sizing: .fill)
    defer { player.stop() }
    player.hibernationDelay = .milliseconds(150)

    var policy = PlaybackPolicy()
    policy.pauseWhenCovered = true
    player.configure(policy, paused: false)
    for _ in 0..<80 where !player.ready {
        try await Task.sleep(for: .milliseconds(40))
    }
    try #require(player.ready)

    // Cover the desktop window completely with an opaque window so WindowServer marks it invisible (`!windowIsVisible`),
    // matching native full-screen Spaces / 100%-covered displays.
    let cover = NSWindow(contentRect: frame.insetBy(dx: -8, dy: -8), styleMask: .borderless, backing: .buffered, defer: false)
    cover.isReleasedWhenClosed = false
    cover.isOpaque = true
    cover.backgroundColor = .darkGray
    cover.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
    cover.collectionBehavior = [.canJoinAllSpaces, .stationary]
    cover.orderFrontRegardless()
    defer {
        cover.orderOut(nil)
        cover.close()
    }

    // Yield briefly so WindowServer can deliver NSWindow.didChangeOcclusionStateNotification when active.
    for _ in 0..<25 where player.windowIsVisible {
        try await Task.sleep(for: .milliseconds(30))
    }
    if player.windowIsVisible {
        // Fallback for non-GUI xctest sessions where WindowServer does not deliver occlusionState updates.
        player.setOccluded(true)
    }
    for _ in 0..<60 where !player.isHibernated {
        try await Task.sleep(for: .milliseconds(40))
    }
    #expect(player.reason == .covered)
    #expect(player.isHibernated)
    // Must retain the cached poster backdrop (not black) so Mission Control & Space switches never flash black.
    #expect(player.hasFreezeBackdrop)

    // Entering system sleep drops the bitmap immediately for zero sleep RAM.
    policy.sleeping = true
    player.configure(policy, paused: false)
    #expect(player.reason == .sleep)
    #expect(!player.hasFreezeBackdrop)

    // Waking from sleep directly into a covered state must automatically restore the backdrop while staying hibernated.
    policy.sleeping = false
    player.configure(policy, paused: false)
    #expect(player.reason == .covered)
    #expect(player.isHibernated)
    for _ in 0..<60 where !player.hasFreezeBackdrop {
        try await Task.sleep(for: .milliseconds(40))
    }
    #expect(player.hasFreezeBackdrop)
    #expect(player.isHibernated)
}

@Test func sweepLineOcclusionAndWindowServerShortCircuit() {
    let target = CGRect(x: 0, y: 0, width: 100, height: 100)
    // Overlapping rectangles: [0..60, 0..60] (3600) + [40..100, 40..100] (3600) - overlap [40..60, 40..60] (400) = 6800 -> 0.68
    let rects = [
        CGRect(x: 0, y: 0, width: 60, height: 60),
        CGRect(x: 40, y: 40, width: 60, height: 60)
    ]
    let fraction = WindowOcclusion.coveredFraction(of: target, by: rects)
    #expect(abs(fraction - 0.68) < 0.0001)

    let hiddenDisplay = WindowOcclusion.DisplayArea(
        id: "fullscreen-space",
        frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        alreadyHiddenByWindowServer: true
    )
    let result = WindowOcclusion.occludedDisplays(
        displays: [hiddenDisplay],
        primaryHeight: 1080,
        windows: [],
        ignoringPID: 1
    )
    #expect(result == ["fullscreen-space"])

    let w1 = [WindowOcclusion.WindowRect(bounds: CGRect(x: 10, y: 20, width: 500, height: 400), layer: 0, alpha: 1, ownerPID: 42)]
    let w2 = [WindowOcclusion.WindowRect(bounds: CGRect(x: 14, y: 20, width: 500, height: 400), layer: 0, alpha: 1, ownerPID: 42)]
    #expect(WindowOcclusion.geometrySignature(windows: w1, ignoringPID: 1) !=
            WindowOcclusion.geometrySignature(windows: w2, ignoringPID: 1))
}

@Test func posterCachePersistsAcrossMemoryEviction() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "PosterCacheTest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let cache = PosterCache(directory: dir, maxMemoryEntries: 2)
    let first = try await cache.poster(for: sampleVideo, maximumSize: CGSize(width: 480, height: 270))
    #expect(first.width > 0 && first.width <= 480)

    let jpgs = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "jpg" }
    #expect(jpgs.count == 1)

    await cache.clearMemory()
    let fromDisk = try await cache.poster(for: sampleVideo, maximumSize: CGSize(width: 480, height: 270))
    #expect(fromDisk.width == first.width && fromDisk.height == first.height)
}

@Test @MainActor func inFlightProxyLeaseSurvivesOriginatorClearAndCancel() async throws {
    let files = makeScratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)

    let localClip = files.root.appending(path: "LeaseInput.mp4")
    try FileManager.default.copyItem(at: portraitFixture, to: localClip)

    let controller = WallController(files: files)
    defer { controller.stop() }
    let monitors = [
        Monitor(id: "m1", name: "M1", frame: CGRect(x: 0, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 640, height: 360), builtIn: true, isMain: true),
        Monitor(id: "m2", name: "M2", frame: CGRect(x: 320, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 640, height: 360), builtIn: false)
    ]
    controller.sync(monitors)
    let slot1 = controller.slots[0]
    let slot2 = controller.slots[1]

    slot1.select(.file(localClip))
    slot2.select(.file(localClip))
    for _ in 0..<100 where (slot1.player?.ready != true || slot2.player?.ready != true) {
        try await Task.sleep(for: .milliseconds(30))
    }

    // Race A: Both start shared export, originator cancels immediately; subscriber 2 must still finish cleanly.
    slot1.useEconomy(true)
    slot2.useEconomy(true)
    slot1.cancel()
    for _ in 0..<150 where (slot2.loading || slot2.progress != nil) {
        try await Task.sleep(for: .milliseconds(30))
    }
    let sharedID = try #require(slot2.assignment?.proxy)
    #expect(slot2.assignment?.useProxy == true)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(sharedID).path))

    // Race B: Slot 1 starts adopting the existing shared proxy, and Slot 2 immediately clears before Slot 1 is ready.
    slot1.useEconomy(true)
    slot2.clear()
    #expect(FileManager.default.fileExists(atPath: files.copyURL(sharedID).path))
    for _ in 0..<100 where slot1.loading {
        try await Task.sleep(for: .milliseconds(30))
    }
    #expect(slot1.assignment?.proxy == sharedID)
    #expect(slot1.player?.ready == true)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(sharedID).path))

    slot1.clear()
    #expect(!FileManager.default.fileExists(atPath: files.copyURL(sharedID).path))
}

@Test @MainActor func offlineFallbackRejectsDestructivePresetSwitch() async throws {
    let files = makeScratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)

    let proxyID = UUID()
    try FileManager.default.copyItem(at: portraitFixture, to: files.copyURL(proxyID))
    let offlineURL = URL(filePath: "/Volumes/MistWallUnmountedTestDrive_992/Clip.mp4")
    let saved = Settings(assignments: [
        "m1": Assignment(source: .file(offlineURL), proxy: proxyID, useProxy: false, preset: .balanced)
    ])
    try files.save(saved)

    let controller = WallController(files: files)
    defer { controller.stop() }
    controller.sync([
        Monitor(id: "m1", name: "M1", frame: CGRect(x: 0, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 640, height: 360), builtIn: true, isMain: true)
    ])
    let slot = controller.slots[0]
    for _ in 0..<100 where (slot.loading || slot.player?.ready != true) {
        try await Task.sleep(for: .milliseconds(30))
    }
    #expect(slot.usingOfflineProxyFallback)
    #expect(slot.playingProxy)
    #expect(slot.player?.ready == true)

    slot.setEconomyPreset(.sharp)
    #expect(slot.error != nil)
    #expect(slot.assignment?.preset == .balanced)
    #expect(slot.assignment?.proxy == proxyID)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(proxyID).path))
}

@Test func segmentTreeSweepHandlesDenseOverlappingWindows() {
    let target = CGRect(x: 0, y: 0, width: 1000, height: 1000)
    // 200 overlapping 100x1000 vertical strips shifted by 4px cover x in [0, 896], y in [0, 1000] -> 0.896
    var rects = [CGRect]()
    for i in 0..<200 {
        rects.append(CGRect(x: CGFloat(i * 4), y: 0, width: 100, height: 1000))
    }
    let fraction = WindowOcclusion.coveredFraction(of: target, by: rects)
    #expect(abs(fraction - 0.896) < 0.0001)
}

@Test func missionControlPlaybackOptionIsOptInAndRespectsWindowServerVisibility() throws {
    let dockPID: Int32 = 51548
    let appPID: Int32 = 777
    let ownPID: Int32 = 1

    let desktopDisplay = WindowOcclusion.DisplayArea(
        id: "desktop",
        frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
        visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1084),
        alreadyHiddenByWindowServer: false
    )
    let nativeFullScreenDisplay = WindowOcclusion.DisplayArea(
        id: "fullscreen",
        frame: CGRect(x: -1920, y: 37, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 37, width: 1920, height: 1080),
        alreadyHiddenByWindowServer: true
    )
    let displays = [desktopDisplay, nativeFullScreenDisplay]

    // Normal Dock bar (layer 20) must never be misclassified as Mission Control.
    let normalDockBar = [
        WindowOcclusion.WindowRect(bounds: CGRect(x: 100, y: 1040, width: 1200, height: 77), layer: 20, alpha: 1, ownerPID: dockPID)
    ]
    #expect(WindowOcclusion.missionControlDisplays(displays: displays, primaryHeight: 1117, windows: normalDockBar, dockPID: dockPID).isEmpty)

    // Empty desktop with Mission Control active: Dock's layer-18 & layer-0 overlays must NOT falsely occlude an empty desktop.
    let emptyDesktopMC = [
        WindowOcclusion.WindowRect(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), layer: 18, alpha: 1, ownerPID: dockPID),
        WindowOcclusion.WindowRect(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), layer: 0, alpha: 1, ownerPID: dockPID)
    ]
    #expect(WindowOcclusion.occludedDisplays(
        displays: [desktopDisplay],
        primaryHeight: 1117,
        windows: emptyDesktopMC,
        ignoringPID: ownPID,
        dockPID: dockPID,
        allowMissionControlPlayback: false
    ).isEmpty)

    // Maximized window shrunk by macOS Mission Control (layer 0 bounds smaller than full screen) + active Dock layer-18 overlays.
    let shrunkWindowWithMC = [
        WindowOcclusion.WindowRect(bounds: CGRect(x: 120, y: 260, width: 1100, height: 640), layer: 0, alpha: 1, ownerPID: appPID),
        WindowOcclusion.WindowRect(bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117), layer: 18, alpha: 1, ownerPID: dockPID),
        WindowOcclusion.WindowRect(bounds: CGRect(x: -1920, y: 0, width: 1920, height: 1080), layer: 18, alpha: 1, ownerPID: dockPID)
    ]
    #expect(WindowOcclusion.missionControlDisplays(
        displays: displays,
        primaryHeight: 1117,
        windows: shrunkWindowWithMC,
        dockPID: dockPID
    ) == ["desktop", "fullscreen"])

    // Default (opt-in OFF): previously covered desktop STAYS occluded even when macOS shrinks window bounds in Mission Control,
    // preserving the zero-cost static poster backdrop without waking decoders.
    #expect(WindowOcclusion.occludedDisplays(
        displays: displays,
        primaryHeight: 1117,
        windows: shrunkWindowWithMC,
        ignoringPID: ownPID,
        dockPID: dockPID,
        allowMissionControlPlayback: false,
        previouslyOccluded: ["desktop", "fullscreen"]
    ) == ["desktop", "fullscreen"])

    // Opt-in ON: visible desktop display unoccludes to resume playback, while native full-screen Space remains occluded.
    #expect(WindowOcclusion.occludedDisplays(
        displays: displays,
        primaryHeight: 1117,
        windows: shrunkWindowWithMC,
        ignoringPID: ownPID,
        dockPID: dockPID,
        allowMissionControlPlayback: true,
        previouslyOccluded: ["desktop", "fullscreen"]
    ) == ["fullscreen"])

    // Settings defaults to false (backward-compatible with legacy JSON) and round-trips when enabled.
    let legacy = Data(#"{"assignments":{},"allPaused":false,"pauseWhenCovered":true,"pauseOnLowPower":true}"#.utf8)
    var decoded = try JSONDecoder().decode(Settings.self, from: legacy)
    #expect(decoded.playInMissionControl == false)
    decoded.playInMissionControl = true
    let roundTripped = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(decoded))
    #expect(roundTripped.playInMissionControl == true)
}
