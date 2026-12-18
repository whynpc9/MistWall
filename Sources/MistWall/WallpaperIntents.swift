import AppIntents
import Foundation
import WallpaperCore

enum WallpaperPlaybackCommand: String, AppEnum {
    case pause
    case resume
    case toggle

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Playback Action")
    static let caseDisplayRepresentations: [WallpaperPlaybackCommand: DisplayRepresentation] = [
        .pause: "Pause All",
        .resume: "Resume",
        .toggle: "Toggle Pause and Resume"
    ]
}

struct ControlWallpaperPlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause or Resume Live Wallpapers"
    static let description = IntentDescription("Control MistWall playback on all displays.")
    static let openAppWhenRun = false

    @Parameter(title: "Action", default: .toggle)
    var command: WallpaperPlaybackCommand

    init() {}
    init(command: WallpaperPlaybackCommand) { self.command = command }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "MistWall isn’t running in the background.")
        }
        let nextPaused: Bool = switch command {
        case .pause: true
        case .resume: false
        case .toggle: !controller.isEffectivelyAllPaused
        }
        controller.setAllPaused(nextPaused)
        return .result(dialog: nextPaused ? "Paused all live wallpapers." : "Resumed live wallpapers.")
    }
}

struct NextWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Live Wallpaper"
    static let description = IntentDescription("Advance to the next video in Favorites or a local folder.")
    static let openAppWhenRun = false

    @Parameter(title: "Display number (leave blank for all rotating displays)")
    var displayNumber: Int?

    init() {}
    init(displayNumber: Int? = nil) { self.displayNumber = displayNumber }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "MistWall isn’t running in the background.")
        }
        if let displayNumber {
            let idx = displayNumber - 1
            guard controller.slots.indices.contains(idx) else {
                return .result(dialog: "Display \(displayNumber) was not found.")
            }
            let switched = controller.advanceWallpaper(for: controller.slots[idx])
            return .result(dialog: switched ? "Changed the wallpaper on display \(displayNumber)." : "This display has no rotation or favorites to advance.")
        }
        let switched = controller.advanceWallpaper(for: nil)
        return .result(dialog: switched ? "Switched to the next live wallpaper." : "No rotation or favorites list has at least two videos.")
    }
}

struct SetEconomyWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Economy Copies"
    static let description = IntentDescription("Switch between local HEVC economy copies and original videos across displays.")
    static let openAppWhenRun = false

    @Parameter(title: "Use Economy Copy", default: true)
    var enabled: Bool

    init() {}
    init(enabled: Bool) { self.enabled = enabled }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "MistWall isn’t running in the background.")
        }
        if enabled {
            let candidates = controller.economyCandidates().count
            controller.enableEconomyForAll()
            if candidates == 1 { return .result(dialog: "Enabled an economy copy on one display.") }
            return .result(dialog: candidates > 0 ? "Enabled economy copies on \(candidates) displays." : "No displays need economy copies.")
        } else {
            let count = controller.switchable(toEconomy: false).count
            controller.switchCachedMovies(toEconomy: false)
            if count == 1 { return .result(dialog: "Switched one display back to the original video.") }
            return .result(dialog: count > 0 ? "Switched \(count) displays back to the original videos." : "All displays already use the originals.")
        }
    }
}

struct ApplyLocalWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Local Video Wallpaper"
    static let description = IntentDescription("Use a local MP4 or MOV video as a live wallpaper.")
    static let openAppWhenRun = false

    @Parameter(title: "Video File")
    var file: IntentFile

    @Parameter(title: "Display number (leave blank for all displays)")
    var displayNumber: Int?

    init() {}
    init(file: IntentFile, displayNumber: Int? = nil) {
        self.file = file
        self.displayNumber = displayNumber
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "MistWall isn’t running in the background.")
        }
        guard let url = file.fileURL, url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            return .result(dialog: "Choose a readable local MP4 or MOV file.")
        }
        guard (try? await Movie(url: url)) != nil else {
            return .result(dialog: "Can’t play “\(url.lastPathComponent)”. Choose a valid local MP4 or MOV video.")
        }
        if let displayNumber {
            let idx = displayNumber - 1
            guard controller.slots.indices.contains(idx) else {
                return .result(dialog: "Display \(displayNumber) was not found.")
            }
            controller.slots[idx].select(.file(url))
            return .result(dialog: "Set the wallpaper on display \(displayNumber) to “\(url.lastPathComponent)”.")
        }
        for (i, slot) in controller.slots.enumerated() {
            slot.select(.file(url), recordInCatalog: i == 0)
        }
        return .result(dialog: "Applied wallpaper “\(url.lastPathComponent)”.")
    }
}

struct MistWallFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "MistWall Focus Filter"
    static let description: LocalizedStringResource? = "Automatically pause live wallpapers or prefer economy copies when a Focus is active."

    // Neutral `false` defaults ensure macOS restores normal playback when Focus ends (`MistWallFocusFilter().perform()`).
    @Parameter(title: "Pause live wallpapers during Focus", default: false)
    var pausePlayback: Bool

    @Parameter(title: "Prefer existing economy copies", default: false)
    var preferEconomy: Bool

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource = pausePlayback ? "Pause all live wallpapers" : (preferEconomy ? "Prefer economy copies" : "Keep playing normally")
        return DisplayRepresentation(title: "MistWall Live Wallpapers", subtitle: subtitle)
    }

    init() {
        self.pausePlayback = false
        self.preferEconomy = false
    }

    init(pausePlayback: Bool, preferEconomy: Bool) {
        self.pausePlayback = pausePlayback
        self.preferEconomy = preferEconomy
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WallController.shared?.setFocusFilter(pausePlayback: pausePlayback, preferEconomy: preferEconomy)
        return .result()
    }
}

struct MistWallShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NextWallpaperIntent(),
            phrases: [
                "Change the wallpaper with \(.applicationName)",
                "Next wallpaper in \(.applicationName)"
            ],
            shortTitle: "Next Wallpaper",
            systemImageName: "forward.end.fill"
        )
        AppShortcut(
            intent: ControlWallpaperPlaybackIntent(),
            phrases: [
                "Toggle playback in \(.applicationName)",
                "Pause or resume \(.applicationName)"
            ],
            shortTitle: "Pause or Resume Wallpaper",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: SetEconomyWallpaperIntent(),
            phrases: [
                "Enable power saving in \(.applicationName)"
            ],
            shortTitle: "Wallpaper Economy Copies",
            systemImageName: "leaf.fill"
        )
    }
}
