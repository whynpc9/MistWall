import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

private let clipA = URL(filePath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appending(path: "Resources/Dusk.mp4")

private let clipB: URL = {
    Bundle.module.url(forResource: "Portrait", withExtension: "mp4", subdirectory: "Fixtures")!
}()

@MainActor
private final class MockDesktopWallpaperAdapter: DesktopWallpaperAdapting {
    var activeImages: [String: StaticWallpaperBackup] = [:]
    var applyCount = 0
    var restoreCount = 0
    var failNextRestore = false

    func currentDesktopImage(for monitor: Monitor) -> StaticWallpaperBackup? {
        activeImages[monitor.id]
    }

    func applyDesktopImage(url: URL, sizing: Sizing, to monitor: Monitor) throws -> Bool {
        applyCount += 1
        let scaling: UInt = sizing == .stretch ? 1 : 3
        activeImages[monitor.id] = StaticWallpaperBackup(
            url: url,
            bookmark: nil,
            scalingRawValue: scaling,
            allowClipping: sizing == .fill
        )
        return true
    }

    func restoreDesktopImage(_ backup: StaticWallpaperBackup, to monitor: Monitor) throws -> Bool {
        if failNextRestore {
            failNextRestore = false
            return false
        }
        restoreCount += 1
        activeImages[monitor.id] = backup
        return true
    }
}

@Test @MainActor func staticWallpaperSyncIsOptInBacksUpOriginalAndRestoresCleanly() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "MistWallPhase4-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    let origSys1 = root.appending(path: "SystemOriginal1.jpg")
    let origSys2 = root.appending(path: "SystemOriginal2.jpg")
    try Data([0xFF, 0xD8, 0xFF]).write(to: origSys1)
    try Data([0xFF, 0xD8, 0xFF]).write(to: origSys2)

    let mock = MockDesktopWallpaperAdapter()
    mock.activeImages["m1"] = StaticWallpaperBackup(url: origSys1, bookmark: nil, scalingRawValue: 3, allowClipping: true)
    mock.activeImages["m2"] = StaticWallpaperBackup(url: origSys2, bookmark: nil, scalingRawValue: 3, allowClipping: false)

    let files = SettingsFiles(root: root)
    let controller = WallController(files: files, wallpaperAdapter: mock)
    defer { controller.stop() }
    controller.set(\.crossfade, false)

    let monitors = [
        Monitor(id: "m1", name: "M1", frame: CGRect(x: 0, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 1920, height: 1080), builtIn: true, isMain: true),
        Monitor(id: "m2", name: "M2", frame: CGRect(x: 320, y: 0, width: 320, height: 180),
                pixels: CGSize(width: 1920, height: 1080), builtIn: false)
    ]
    controller.sync(monitors)
    let s1 = controller.slots[0]
    let s2 = controller.slots[1]

    s1.select(.file(clipA))
    s2.select(.file(clipB))
    for _ in 0..<100 where (s1.loading || s2.loading) { try await Task.sleep(for: .milliseconds(30)) }

    // 1. Default opt-out: system desktop wallpaper MUST NOT be touched at all.
    #expect(controller.settings.syncStaticFrame == false)
    #expect(mock.applyCount == 0)
    #expect(mock.activeImages["m1"]?.url == origSys1)
    #expect(mock.activeImages["m2"]?.url == origSys2)

    // 2. Opt-in: backs up originals and applies unique StaticFrames/*.jpg per screen.
    controller.setStaticFrameSync(true)
    for _ in 0..<60 where mock.applyCount < 2 { try await Task.sleep(for: .milliseconds(30)) }
    #expect(mock.applyCount == 2)
    let synced1 = try #require(mock.activeImages["m1"]?.url)
    let synced2 = try #require(mock.activeImages["m2"]?.url)
    #expect(synced1 != origSys1 && synced1.pathExtension == "jpg")
    #expect(synced2 != origSys2 && synced2.pathExtension == "jpg")
    #expect(controller.settings.staticWallpaperBackups?["m1"]?.url == origSys1)
    #expect(controller.settings.staticWallpaperBackups?["m2"]?.url == origSys2)

    // 3. Re-syncing (e.g. changing video) MUST NOT overwrite the original system wallpaper backup with our managed JPEG!
    s1.select(.file(clipB))
    for _ in 0..<100 where (s1.loading || mock.applyCount < 3) { try await Task.sleep(for: .milliseconds(30)) }
    #expect(controller.settings.staticWallpaperBackups?["m1"]?.url == origSys1)
    #expect(mock.activeImages["m1"]?.url != synced1)

    // 4. Swapping onto an empty display restores the vacated display's original static wallpaper!
    s1.clear()
    #expect(mock.activeImages["m1"]?.url == origSys1)
    #expect(mock.activeImages["m2"]?.url == synced2)
    #expect(controller.swap(s2, s1))
    for _ in 0..<60 where mock.activeImages["m1"]?.url == origSys1 { try await Task.sleep(for: .milliseconds(30)) }
    #expect(mock.activeImages["m2"]?.url == origSys2)
    #expect(mock.activeImages["m1"]?.url != origSys1)

    // 5. Failed restoration preserves backup so a subsequent retry restores the original wallpaper cleanly.
    mock.failNextRestore = true
    controller.setStaticFrameSync(false)
    #expect(controller.settings.staticWallpaperBackups?["m1"]?.url == origSys1)
    // Reconnect/retry when syncStaticFrame == false automatically completes the pending restore.
    controller.sync(monitors)
    #expect(mock.activeImages["m1"]?.url == origSys1)
    #expect(controller.settings.staticWallpaperBackups == nil)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "StaticFrames").path))
}
