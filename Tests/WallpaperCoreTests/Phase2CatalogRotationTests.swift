import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

private let demoClip = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Resources/Dusk.mp4")

private let portraitClip: URL = {
    Bundle.module.url(forResource: "Portrait", withExtension: "mp4", subdirectory: "Fixtures")!
}()

private func phase2Scratch() -> SettingsFiles {
    SettingsFiles(root: FileManager.default.temporaryDirectory.appending(path: "MistWallPhase2-\(UUID().uuidString)"))
}

@Test func catalogPreservesFavoritesAndCapsRecentHistory() throws {
    var settings = Settings()
    for i in 0..<25 {
        let url = URL(filePath: "/tmp/video-\(i).mp4")
        settings.recordCatalogUse(of: .file(url), now: Double(1000 + i))
    }
    #expect(settings.catalog?.count == Settings.maxRecentCatalogItems)

    // Mark two older clips as favorites; they must never be evicted by newer recent items.
    let favA = Source.file(URL(filePath: "/tmp/fav-a.mp4"))
    let favB = Source.file(URL(filePath: "/tmp/fav-b.mp4"))
    #expect(settings.toggleFavorite(for: favA, now: 500) == true)
    #expect(settings.toggleFavorite(for: favB, now: 501) == true)

    for i in 25..<50 {
        settings.recordCatalogUse(of: .file(URL(filePath: "/tmp/video-\(i).mp4")), now: Double(2000 + i))
    }
    #expect(settings.isFavorite(favA))
    #expect(settings.isFavorite(favB))
    #expect(settings.catalog?.count == Settings.maxRecentCatalogItems + 2)

    // Round-trip serialization
    let encoded = try JSONEncoder().encode(settings)
    let decoded = try JSONDecoder().decode(Settings.self, from: encoded)
    #expect(decoded == settings)
}

@Test func folderScannerSortsNaturallyAndHealsMovedFolderBookmark() throws {
    let files = phase2Scratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    let folder = files.root.appending(path: "Wallpapers", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    for name in ["scene10.mp4", "scene2.mov", "scene1.m4v", ".hidden.mp4", "notes.txt"] {
        try Data([0x00]).write(to: folder.appending(path: name))
    }

    let listed = WallpaperFolderScanner.videos(in: folder).map(\.lastPathComponent)
    #expect(listed == ["scene1.m4v", "scene2.mov", "scene10.mp4"])

    var rule = RotationRule(mode: .folder, folderURL: folder, folderBookmark: Source.makeBookmark(for: folder))
    let movedFolder = files.root.appending(path: "RenamedWallpapers", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: folder, to: movedFolder)

    let healed = try #require(WallpaperFolderScanner.resolveFolder(&rule))
    #expect(healed.standardizedFileURL == movedFolder.standardizedFileURL)
    #expect(rule.folderURL?.standardizedFileURL == movedFolder.standardizedFileURL)
}

@Test @MainActor func playlistRotationSupportsIndependentLinkedAndSharedModes() async throws {
    let files = phase2Scratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    let folderA = files.root.appending(path: "FolderA", directoryHint: .isDirectory)
    let folderB = files.root.appending(path: "FolderB", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

    let a1 = folderA.appending(path: "a1.mp4")
    let a2 = folderA.appending(path: "a2.mp4")
    let b1 = folderB.appending(path: "b1.mp4")
    let b2 = folderB.appending(path: "b2.mp4")
    for dest in [a1, b1] { try FileManager.default.copyItem(at: demoClip, to: dest) }
    for dest in [a2, b2] { try FileManager.default.copyItem(at: portraitClip, to: dest) }

    let controller = WallController(files: files)
    defer { controller.stop() }
    // Disable crossfade in fast unit tests so transitions finalize immediately, then test crossfade separately below.
    controller.set(\.crossfade, false)
    controller.sync([
        Monitor(id: "d1", name: "D1", frame: CGRect(x: 0, y: 0, width: 240, height: 135),
                pixels: CGSize(width: 480, height: 270), builtIn: true, isMain: true),
        Monitor(id: "d2", name: "D2", frame: CGRect(x: 240, y: 0, width: 240, height: 135),
                pixels: CGSize(width: 480, height: 270), builtIn: false)
    ])
    let s1 = controller.slots[0]
    let s2 = controller.slots[1]

    s1.select(.file(a1))
    s2.select(.file(b1))
    for _ in 0..<100 where (s1.loading || s2.loading) { try await Task.sleep(for: .milliseconds(30)) }
    #expect(s1.currentURL?.lastPathComponent == "a1.mp4")
    #expect(s2.currentURL?.lastPathComponent == "b1.mp4")

    controller.setRotationRule(RotationRule(mode: .folder, folderURL: folderA, shuffle: false, intervalMinutes: 0), for: s1)
    controller.setRotationRule(RotationRule(mode: .folder, folderURL: folderB, shuffle: false, intervalMinutes: 0), for: s2)

    // 1. Independent mode: advancing s1 only changes s1 -> a2.mp4, leaving s2 on b1.mp4.
    #expect(controller.settings.syncMode == .independent)
    #expect(controller.advanceWallpaper(for: s1))
    for _ in 0..<100 where (s1.loading || s2.loading) { try await Task.sleep(for: .milliseconds(30)) }
    #expect(s1.currentURL?.lastPathComponent == "a2.mp4")
    #expect(s2.currentURL?.lastPathComponent == "b1.mp4")

    // 2. Linked advance mode: advancing s1 advances BOTH s1 (a2 -> a1) and s2 (b1 -> b2).
    controller.setSyncMode(.linkedAdvance)
    #expect(controller.advanceWallpaper(for: s1))
    for _ in 0..<100 where (s1.loading || s2.loading) { try await Task.sleep(for: .milliseconds(30)) }
    #expect(s1.currentURL?.lastPathComponent == "a1.mp4")
    #expect(s2.currentURL?.lastPathComponent == "b2.mp4")

    // 3. Shared clip mode: advancing puts the exact same clip (a2.mp4) onto both displays.
    controller.setSyncMode(.sharedClip)
    for _ in 0..<100 where (s1.loading || s2.loading) { try await Task.sleep(for: .milliseconds(30)) }
    #expect(s1.currentURL?.standardizedFileURL == s2.currentURL?.standardizedFileURL)

    #expect(controller.advanceWallpaper(for: s1))
    for _ in 0..<100 where (s1.loading || s2.loading) { try await Task.sleep(for: .milliseconds(30)) }
    #expect(s1.currentURL?.lastPathComponent == "a2.mp4")
    #expect(s2.currentURL?.lastPathComponent == "a2.mp4")
}

@Test @MainActor func crossfadeTransitionReplacesPlayerWithoutLeaking() async throws {
    let files = phase2Scratch()
    defer { try? FileManager.default.removeItem(at: files.root) }
    let controller = WallController(files: files)
    defer { controller.stop() }
    #expect(controller.settings.crossfade == true)

    controller.sync([
        Monitor(id: "main", name: "Main", frame: CGRect(x: 0, y: 0, width: 240, height: 135),
                pixels: CGSize(width: 480, height: 270), builtIn: true, isMain: true)
    ])
    let slot = controller.slots[0]
    slot.select(.file(demoClip))
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    weak var weakFirst: DesktopPlayer?
    do {
        let firstPlayer = try #require(slot.player)
        weakFirst = firstPlayer
    }

    slot.select(.file(portraitClip))
    for _ in 0..<100 where slot.loading { try await Task.sleep(for: .milliseconds(30)) }
    let secondPlayer = try #require(slot.player)
    #expect(secondPlayer !== weakFirst)
    #expect(slot.currentURL?.standardizedFileURL == portraitClip.standardizedFileURL)

    // Wait past the 0.38s fade window so outgoing retirement completes and deallocates cleanly.
    for _ in 0..<30 where weakFirst != nil {
        try await Task.sleep(for: .milliseconds(40))
    }
    #expect(weakFirst == nil)
    #expect(slot.player === secondPlayer)
    #expect(secondPlayer.ready)

    // Clearing a rotating slot must also reset its rotation rule so system wallpaper is not overwritten.
    controller.setRotationRule(RotationRule(mode: .favorites, intervalMinutes: 15), for: slot)
    #expect(controller.rotationRule(for: slot).isActive)
    slot.clear()
    #expect(!controller.rotationRule(for: slot).isActive)
}
