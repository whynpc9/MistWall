import AppKit
import Foundation
import Testing
@testable import MistWall
@testable import WallpaperCore

/// Opt-in only. Replays the configured files through real desktop windows without editing the live settings.
/// Quit MistWall first. This injects topology changes into the controller, never into macOS.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MISTWALL_LIVE_TEST"] == "1"))
@MainActor func connectedPlaybackAndReconciliation() async throws {
    _ = NSApplication.shared
    let live = SettingsFiles(root: URL.applicationSupportDirectory.appending(path: "MistWall"))
    let scratch = SettingsFiles(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: scratch.root) }
    let liveBytes = try Data(contentsOf: live.settingsURL)
    var config = try live.load()
    let physical = Monitor.connected(knownKeys: Set(config.assignments.keys))
    let monitors = config.bind(physical)
    try #require(monitors.count >= 2)
    let ids = monitors.map(\.id)
    try #require(Set(ids).count == monitors.count)
    try FileManager.default.createDirectory(at: scratch.copies, withIntermediateDirectories: true)
    for id in ids {
        var item = try #require(config.assignments[id])
        guard case .file = item.source else {
            Issue.record("Each screen needs an assigned local movie")
            return
        }
        item.paused = false
        if let copy = item.proxy, FileManager.default.fileExists(atPath: live.copyURL(copy).path) {
            try FileManager.default.copyItem(at: live.copyURL(copy), to: scratch.copyURL(copy))
        } else {
            item.proxy = nil
        }
        item.useProxy = false
        config.assignments[id] = item
    }
    config.allPaused = false
    config.pauseWhenCovered = false
    try scratch.save(config)
    let controller = WallController(files: scratch)
    defer { controller.stop() }
    controller.start()
    try await waitForPlayback(controller)
    try #require(controller.slots.count == monitors.count)
    let firstPlayers = try controller.slots.map { try #require($0.player) }
    let positions = firstPlayers.map(\.position)
    let loops = firstPlayers.map(\.loops)
    try await Task.sleep(for: .seconds(2))
    for i in firstPlayers.indices {
        let player = firstPlayers[i]
        #expect(player.frame == monitors[i].frame)
        #expect(player.position - positions[i] > 1 || player.loops > loops[i])
        #expect(controller.slots[i].currentURL == config.assignments[ids[i]]?.source.url)
    }

    controller.identify()
    try await Task.sleep(for: .milliseconds(250))
    for i in monitors.indices {
        let identifier = NSUserInterfaceItemIdentifier("MistWallIdentify-\(i + 1)")
        let marker = try #require(NSApp.windows.first { $0.identifier == identifier })
        #expect(marker.isVisible && marker.ignoresMouseEvents)
        #expect(abs(marker.frame.midX - monitors[i].frame.midX) <= 1)
        #expect(abs(marker.frame.midY - monitors[i].frame.midY) <= 1)
    }
    try await Task.sleep(for: .seconds(2.8))
    #expect(!NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("MistWallIdentify-") == true && $0.isVisible })

    let external = controller.slots.filter { !$0.monitor.builtIn }
    let a = external.first ?? controller.slots[0]
    let b = try #require(controller.slots.first { $0 !== a && !$0.monitor.builtIn } ??
                         controller.slots.first { $0 !== a })
    let aMovie = a.currentURL, bMovie = b.currentURL
    let aPlayer = try #require(a.player), bPlayer = try #require(b.player)
    a.setSizing(.fit)
    b.setSizing(.fill)
    a.setPaused(true)
    try #require(controller.swap(a, b))
    #expect(a.player === bPlayer && b.player === aPlayer)
    #expect(a.currentURL == bMovie && b.currentURL == aMovie)
    #expect(a.assignment?.proxy == config.assignments[b.id]?.proxy)
    #expect(b.assignment?.proxy == config.assignments[a.id]?.proxy)
    #expect(a.reason == .user && b.reason == nil)
    #expect(a.assignment?.sizing == .fit && b.assignment?.sizing == .fill)
    #expect(a.player?.frame == a.monitor.frame && b.player?.frame == b.monitor.frame)
    let swapped = try scratch.load()
    #expect(swapped.assignments[a.id]?.source.url == bMovie)
    #expect(swapped.assignments[b.id]?.source.url == aMovie)

    // Detach one screen, then reattach it in a different enumeration order.
    let remaining = monitors.filter { $0.id != a.id }
    controller.sync(remaining)
    #expect(a.player == nil && a.currentURL == nil)
    #expect(b.player === aPlayer)
    #expect(try scratch.load() == swapped)
    controller.sync(monitors.reversed())
    try await waitForPlayback(controller)
    let returned = try #require(controller.slots.first { $0.id == a.id })
    #expect(returned !== a && returned.player !== bPlayer)
    #expect(returned.currentURL == bMovie && returned.reason == .user)
    #expect(returned.player?.frame == a.monitor.frame)
    #expect(!controller.swap(a, b)) // A stale UI reference must not affect the new slot.
    returned.setPaused(false)
    try #require(controller.swap(returned, b))

    // With only the built-in screen left, all external players must actually be released by the slots.
    let oldSlots = controller.slots
    controller.sync(monitors.filter(\.builtIn))
    #expect(oldSlots.filter { !$0.monitor.builtIn }.allSatisfy { $0.player == nil })
    controller.sync(physical)
    try await waitForPlayback(controller)
    for slot in controller.slots {
        #expect(slot.currentURL == config.assignments[slot.id]?.source.url)
        #expect(slot.player?.frame == slot.monitor.frame)
    }
    // Restart using only the saved configuration. No reference to the first controller is needed.
    controller.stop()
    let fresh = WallController(files: scratch)
    defer { fresh.stop() }
    fresh.start()
    try await waitForPlayback(fresh)
    #expect(fresh.slots.count == monitors.count)
    for slot in fresh.slots { #expect(slot.currentURL == config.assignments[slot.id]?.source.url) }
    if !fresh.switchable(toEconomy: true).isEmpty {
        fresh.switchCachedMovies(toEconomy: true)
        try await waitForPlayback(fresh)
        for slot in fresh.slots {
            if let copy = slot.assignment?.proxy {
                #expect(slot.currentURL == scratch.copyURL(copy))
                #expect(slot.info?.hasAudio == false)
            }
        }
        fresh.switchCachedMovies(toEconomy: false)
        try await waitForPlayback(fresh)
        for slot in fresh.slots { #expect(slot.currentURL == config.assignments[slot.id]?.source.url) }
    }
    #expect(try Data(contentsOf: live.settingsURL) == liveBytes)
    print("Checked \(monitors.count) display frames, playback clocks, transfer, detach/return and restoration")
}

@MainActor private func waitForPlayback(_ controller: WallController) async throws {
    for _ in 0..<180 {
        if controller.slots.allSatisfy({
            !$0.loading && $0.player?.ready == true && ($0.reason != nil || $0.player?.playing == true)
        }) { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    Issue.record("Timed out with states: \(controller.slots.map(\.status))")
}
