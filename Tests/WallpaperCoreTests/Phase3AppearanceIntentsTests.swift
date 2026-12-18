import AppIntents
import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

private let lightClip = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Resources/Dusk.mp4")

private let darkClip: URL = {
    Bundle.module.url(forResource: "Portrait", withExtension: "mp4", subdirectory: "Fixtures")!
}()

private func phase3Scratch() -> SettingsFiles {
    SettingsFiles(root: FileManager.default.temporaryDirectory.appending(path: "MistWallPhase3-\(UUID().uuidString)"))
}

@Test @MainActor func lightDarkDualVideoSwitchesAndPreservesBothProxies() async throws {
    let files = phase3Scratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)

    let localLight = files.root.appending(path: "Daytime.mp4")
    let localDark = files.root.appending(path: "Nighttime.mp4")
    try FileManager.default.copyItem(at: lightClip, to: localLight)
    try FileManager.default.copyItem(at: darkClip, to: localDark)

    let controller = WallController(files: files)
    defer { controller.stop() }
    controller.set(\.crossfade, false)
    controller.setDarkAppearance(false)
    controller.sync([
        Monitor(id: "s1", name: "Primary", frame: CGRect(x: 0, y: 0, width: 240, height: 135),
                pixels: CGSize(width: 480, height: 270), builtIn: true, isMain: true)
    ])
    let slot = controller.slots[0]
    slot.select(.file(localLight))
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    #expect(slot.currentURL?.lastPathComponent == "Daytime.mp4")

    // Pair a Dark companion video while in Light mode: active playback remains Daytime.mp4.
    slot.setDarkSource(.file(localDark))
    #expect(slot.assignment?.darkSource == .file(localDark))
    #expect(slot.currentURL?.lastPathComponent == "Daytime.mp4")

    // Use `.saver` preset (15 fps cap) so both 24fps Daytime and 30fps Nighttime clips require economy proxies.
    slot.setEconomyPreset(.saver)

    // Switch to Dark appearance: automatically transitions to Nighttime.mp4.
    controller.setDarkAppearance(true)
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    #expect(slot.currentURL?.lastPathComponent == "Nighttime.mp4")

    // Enable economy proxy while in Dark mode: generates `darkProxy`.
    slot.useEconomy(true)
    for _ in 0..<150 where (slot.loading || slot.progress != nil) { try await Task.sleep(for: .milliseconds(30)) }
    let darkProxyID = try #require(slot.assignment?.darkProxy)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(darkProxyID).path))
    #expect(slot.currentURL == files.copyURL(darkProxyID))

    // Return to Light mode (which has no light proxy yet -> generates light proxy automatically because useProxy == true)
    // and verify `removeAbandonedCopies` keeps BOTH light and dark proxies intact!
    controller.setDarkAppearance(false)
    for _ in 0..<150 where (slot.loading || slot.progress != nil) { try await Task.sleep(for: .milliseconds(30)) }
    let lightProxyID = try #require(slot.assignment?.proxy)
    files.removeAbandonedCopies(keeping: controller.settings)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(lightProxyID).path))
    #expect(FileManager.default.fileExists(atPath: files.copyURL(darkProxyID).path))

    // Removing the Dark binding releases `darkProxy` while keeping `lightProxy`.
    slot.setDarkSource(nil)
    #expect(slot.assignment?.darkSource == nil)
    #expect(!FileManager.default.fileExists(atPath: files.copyURL(darkProxyID).path))
    #expect(FileManager.default.fileExists(atPath: files.copyURL(lightProxyID).path))

    // Relocating while in Dark Mode updates ONLY `darkSource` without overwriting `source`.
    let altDark = files.root.appending(path: "RelocatedNight.mp4")
    try FileManager.default.copyItem(at: darkClip, to: altDark)
    slot.setDarkSource(.file(localDark))
    controller.setDarkAppearance(true)
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    slot.relocate(to: altDark)
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    #expect(slot.assignment?.source == .file(localLight))
    #expect(slot.assignment?.darkSource == .file(altDark))
}

@Test @MainActor func appIntentsAndFocusFilterControlPlaybackCleanly() async throws {
    let files = phase3Scratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)

    let clip1 = files.root.appending(path: "Intent1.mp4")
    let clip2 = files.root.appending(path: "Intent2.mp4")
    try FileManager.default.copyItem(at: lightClip, to: clip1)
    try FileManager.default.copyItem(at: darkClip, to: clip2)

    let controller = WallController(files: files)
    let previousShared = WallController.shared
    WallController.shared = controller
    defer {
        WallController.shared = previousShared
        controller.stop()
    }
    controller.set(\.crossfade, false)
    controller.set(\.pauseWhenCovered, false)
    controller.sync([
        Monitor(id: "s1", name: "Primary", frame: CGRect(x: 0, y: 0, width: 240, height: 135),
                pixels: CGSize(width: 480, height: 270), builtIn: true, isMain: true)
    ])
    let slot = controller.slots[0]

    // 1. ApplyLocalWallpaperIntent
    _ = try await ApplyLocalWallpaperIntent(file: IntentFile(fileURL: clip1), displayNumber: 1).perform()
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    #expect(slot.currentURL?.lastPathComponent == "Intent1.mp4")

    // 2. Favorite two clips and trigger NextWallpaperIntent
    _ = controller.settings.isFavorite(.file(clip1))
    controller.toggleFavorite(for: slot)
    slot.select(.file(clip2))
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    controller.toggleFavorite(for: slot)

    _ = try await NextWallpaperIntent(displayNumber: 1).perform()
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    #expect(slot.currentURL?.lastPathComponent == "Intent1.mp4")

    // 3. ControlWallpaperPlaybackIntent
    _ = try await ControlWallpaperPlaybackIntent(command: .pause).perform()
    #expect(controller.settings.allPaused == true)
    #expect(slot.reason == .user)

    _ = try await ControlWallpaperPlaybackIntent(command: .resume).perform()
    #expect(controller.settings.allPaused == false)

    // 4. MistWallFocusFilter pauses runtime playback without overwriting persisted `settings.allPaused`,
    // and default `MistWallFocusFilter().perform()` (called by macOS on Focus exit) restores playback.
    _ = try await MistWallFocusFilter(pausePlayback: true, preferEconomy: false).perform()
    #expect(controller.focusPaused == true)
    #expect(controller.settings.allPaused == false)
    #expect(slot.reason == .user)

    _ = try await MistWallFocusFilter().perform()
    #expect(controller.focusPaused == false)
    #expect(slot.reason == nil)
}
