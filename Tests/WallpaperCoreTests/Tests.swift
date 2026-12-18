import AVFoundation
import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

@Test func pauseCausesDoNotOverrideEachOther() {
    var policy = PlaybackPolicy()
    #expect(policy.reason(paused: false, visible: true) == nil)
    #expect(policy.reason(paused: false, visible: false) == .covered)
    policy.pauseWhenCovered = false
    #expect(policy.reason(paused: false, visible: false) == nil)
    policy.lowPower = true
    #expect(policy.reason(paused: false, visible: true) == .power)
    policy.pauseOnLowPower = false
    #expect(policy.reason(paused: false, visible: true) == nil)
    policy.overheating = true
    #expect(policy.reason(paused: false, visible: true) == .thermal)
    policy.sleeping = true
    policy.locked = true
    policy.inactive = true
    #expect(policy.reason(paused: false, visible: true) == .sleep)
    policy.sleeping = false
    #expect(policy.reason(paused: false, visible: true) == .locked)
    policy.locked = false
    #expect(policy.reason(paused: false, visible: true) == .session)
    policy.inactive = false
    policy.overheating = false
    policy.allPaused = true
    #expect(policy.reason(paused: false, visible: true) == .user)
    policy.allPaused = false
    #expect(policy.reason(paused: true, visible: true) == .user)
    #expect(policy.reason(paused: false, visible: true) == nil)
}

@Test(arguments: [(3840,2160,1920,1080), (2160,3840,1080,1920), (3440,1440,1920,802), (640,480,640,480),
                  (2001,2001,1080,1080), (1919,1079,1918,1078)])
func proxyRespectsBounds(w: Int, h: Int, x: Int, y: Int) {
    let plan = RenderPlan(bounds: CGRect(x: 0, y: 0, width: w, height: h), transform: .identity, fps: 60)
    #expect(plan.size == CGSize(width: x, height: y))
}

@Test func rotatedVideoTransform() {
    let source = CGRect(x: 0, y: 0, width: 3840, height: 2160)
    let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 120, ty: -17)
    let plan = RenderPlan(bounds: source.applying(rotation), transform: rotation, fps: 24)
    #expect(source.applying(plan.transform) == CGRect(x: 0, y: 0, width: 1080, height: 1920))
}

@Test(arguments: [(60.0,20.0),(59.94,19.98),(30,15),(24,24),(23.976,23.976),(10,10),(0,24),(120,24)])
func proxyRate(input: Double, target: Double) {
    let plan = RenderPlan(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), transform: .identity, fps: Float(input))
    #expect(abs(1 / plan.frameDuration.seconds - target) < 0.01)
}

private func tempFiles() -> SettingsFiles {
    SettingsFiles(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
}

@Test func fourIndependentSettingsAndCopyRemoval() throws {
    let files = tempFiles()
    defer { try? FileManager.default.removeItem(at: files.root) }
    var settings = try files.load()
    let paths = (0..<4).map { files.root.appending(path: "视频 \($0).mp4") }
    for (i, path) in paths.enumerated() {
        settings.assignments["monitor\(i)"] = Assignment(source: .file(path), sizing: i == 1 ? .stretch : .fit,
                                                       paused: i == 2, proxy: UUID(), useProxy: true)
    }
    settings.allPaused = true
    try files.save(settings)
    let saved = try files.load()
    #expect(saved == settings)
    var selected = try #require(saved.assignments["monitor2"])
    let id = try #require(selected.proxy)
    try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)
    try Data().write(to: files.copyURL(id))
    #expect(files.resolve(&selected) == files.copyURL(id))
    files.removeCopy(id)
    #expect(files.resolve(&selected) == paths[2])
    #expect(selected.paused && !selected.useProxy && selected.proxy == nil)
}

@Test @MainActor func displaysReorderAndDisconnect() {
    let files = tempFiles()
    let model = WallController(files: files)
    let monitors = (0..<5).map { i in
        Monitor(id: "uuid\(i)", name: "Display", frame: CGRect(x: (i-1)*1920, y: 0, width: 1920, height: 1080),
                pixels: CGSize(width: 3840, height: 2160), builtIn: i == 0)
    }
    model.sync(monitors)
    let before = model.slots
    model.selection = monitors[3].id
    model.sync(monitors.dropFirst().reversed())
    #expect(model.slots.count == 4)
    #expect(model.slots.first === before[4])
    #expect(model.selected === before[3])
    model.sync([monitors[2]])
    #expect(model.selected === before[2])
    model.sync([])
    #expect(model.selected == nil)
    model.sync(monitors)
    #expect(model.slots.count == 5)
    #expect(model.slots.first !== before.first)
    model.stop()
}

@Test func duplicateUUIDsStaySeparate() {
    let keys = ["a", "b", "b", "c"]
    let resolved = keys.enumerated().map { Monitor.uniqueKey($1, among: keys, display: UInt32($0)) }
    #expect(Set(resolved).count == keys.count)
    #expect(resolved[0] == "a")
}

private let demo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Resources/Dusk.mp4")

@Test @MainActor func packagedMovieIsPlayable() async throws {
    let movie = try await Movie(url: demo)
    #expect(movie.info.size == CGSize(width: 1920, height: 1080))
    #expect(movie.info.duration == 12)
    #expect(movie.info.fps == 24)
    #expect(movie.info.codecName == "H.264")
    #expect(!movie.info.hasAudio)
    let poster = try await Movie.poster(url: demo)
    #expect(poster.width > 0 && poster.width <= 1160)
}

@Test @MainActor func invalidSourceLeavesSelectionUnchanged() async throws {
    let files = tempFiles()
    let slot = DisplaySlot(monitor: Monitor(id: "1", name: "Display", frame: .zero, pixels: .zero, builtIn: false), files: files)
    slot.select(.file(files.root.appending(path: "nonexistent.mp4")))
    for _ in 0..<50 where slot.loading { try await Task.sleep(for: .milliseconds(10)) }
    #expect(slot.error != nil)
    #expect(slot.assignment == nil)
    #expect(slot.info == nil)
    slot.select(.file(demo))
    slot.disconnect()
    try await Task.sleep(for: .milliseconds(80))
    #expect(!slot.loading && slot.assignment == nil && slot.currentURL == nil)
}

@Test @MainActor func rejectsNonVideoFileAndExternalURL() async throws {
    for url in [URL(filePath: #filePath), URL(string: "https://example.invalid/sample.mp4")!] {
        await #expect(throws: (any Error).self) { _ = try await Movie(url: url) }
    }
}

@Test @MainActor func rotatedMovieExportsSilentlyWithoutChangingOriginal() async throws {
    let input = try #require(Bundle.module.url(forResource: "Portrait", withExtension: "mp4", subdirectory: "Fixtures"))
    let before = try Data(contentsOf: input)
    let movie = try await Movie(url: input)
    #expect(movie.info.hasAudio)
    #expect(movie.info.size == CGSize(width: 180, height: 320))
    #expect(try await movie.video.loadTracks(withMediaType: .audio).isEmpty)
    let output = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: output) }
    try await movie.exportEconomy(to: output) { _ in }
    let copy = try await Movie(url: output)
    #expect(copy.info.size == movie.info.size)
    #expect(!copy.info.hasAudio)
    #expect(copy.info.codecName == "HEVC")
    #expect(abs(copy.info.fps - 15) < 0.1)
    #expect(abs(copy.info.duration - movie.info.duration) < 0.08)
    #expect(try Data(contentsOf: input) == before)
}

@Test func keepsOnlyReferencedCopiesAndNonCacheFiles() throws {
    let files = tempFiles()
    defer { try? FileManager.default.removeItem(at: files.root) }
    try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)
    let live = UUID(), abandoned = UUID()
    let other = files.copies.appending(path: "other.mov")
    for url in [files.copyURL(live), files.copyURL(abandoned), other] { try Data([1]).write(to: url) }
    let settings = Settings(assignments: ["disconnected": Assignment(source: .sample, proxy: live)])
    files.removeAbandonedCopies(keeping: settings)
    #expect(FileManager.default.fileExists(atPath: files.copyURL(live).path))
    #expect(!FileManager.default.fileExists(atPath: files.copyURL(abandoned).path))
    #expect(FileManager.default.fileExists(atPath: other.path))
}

@Test func identicalDisplayUnplugKeepsOtherSlot() {
    let both = ["uuid", "uuid"]
    let key = Monitor.uniqueKey("uuid", among: both, display: 3)
    #expect(Monitor.uniqueKey("uuid", among: ["uuid"], display: 3, knownKeys: [key]) == key)
}
