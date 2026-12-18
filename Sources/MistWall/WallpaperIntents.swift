import AppIntents
import Foundation
import WallpaperCore

enum WallpaperPlaybackCommand: String, AppEnum {
    case pause
    case resume
    case toggle

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "播放动作")
    static let caseDisplayRepresentations: [WallpaperPlaybackCommand: DisplayRepresentation] = [
        .pause: "暂停全部",
        .resume: "继续播放",
        .toggle: "切换暂停/继续"
    ]
}

struct ControlWallpaperPlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "暂停或继续动态壁纸"
    static let description = IntentDescription("控制岚映在所有显示器上的动态壁纸播放状态。")
    static let openAppWhenRun = false

    @Parameter(title: "动作", default: .toggle)
    var command: WallpaperPlaybackCommand

    init() {}
    init(command: WallpaperPlaybackCommand) { self.command = command }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "岚映当前未在后台运行。")
        }
        let nextPaused: Bool = switch command {
        case .pause: true
        case .resume: false
        case .toggle: !controller.isEffectivelyAllPaused
        }
        controller.setAllPaused(nextPaused)
        return .result(dialog: nextPaused ? "已暂停所有动态壁纸。" : "已恢复播放动态壁纸。")
    }
}

struct NextWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "切换下一张动态壁纸"
    static let description = IntentDescription("推进岚映的收藏或本地文件夹轮播列表到下一支视频。")
    static let openAppWhenRun = false

    @Parameter(title: "显示器编号（留空为全部轮播屏幕）")
    var displayNumber: Int?

    init() {}
    init(displayNumber: Int? = nil) { self.displayNumber = displayNumber }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "岚映当前未在后台运行。")
        }
        if let displayNumber {
            let idx = displayNumber - 1
            guard controller.slots.indices.contains(idx) else {
                return .result(dialog: "找不到编号为 \(displayNumber) 的显示器。")
            }
            let switched = controller.advanceWallpaper(for: controller.slots[idx])
            return .result(dialog: switched ? "已切换 \(displayNumber) 号显示器的壁纸。" : "该显示器没有可切换的轮播或收藏列表。")
        }
        let switched = controller.advanceWallpaper(for: nil)
        return .result(dialog: switched ? "已切换到下一张动态壁纸。" : "当前没有包含至少两支视频的轮播或收藏列表。")
    }
}

struct SetEconomyWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "切换动态壁纸节能副本"
    static let description = IntentDescription("在低开销本地 HEVC 节能副本与原片画质之间批量切换。")
    static let openAppWhenRun = false

    @Parameter(title: "启用节能副本", default: true)
    var enabled: Bool

    init() {}
    init(enabled: Bool) { self.enabled = enabled }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "岚映当前未在后台运行。")
        }
        if enabled {
            let candidates = controller.economyCandidates().count
            controller.enableEconomyForAll()
            return .result(dialog: candidates > 0 ? "已为 \(candidates) 块显示器启用节能副本。" : "当前没有需要切换节能副本的显示器。")
        } else {
            let count = controller.switchable(toEconomy: false).count
            controller.switchCachedMovies(toEconomy: false)
            return .result(dialog: count > 0 ? "已将 \(count) 块显示器切回原片画质。" : "当前各显示器均已处于原片模式。")
        }
    }
}

struct ApplyLocalWallpaperIntent: AppIntent {
    static let title: LocalizedStringResource = "设置本地视频壁纸"
    static let description = IntentDescription("将指定的本地 MP4 或 MOV 视频设为显示器动态壁纸。")
    static let openAppWhenRun = false

    @Parameter(title: "视频文件")
    var file: IntentFile

    @Parameter(title: "显示器编号（留空为所有屏幕）")
    var displayNumber: Int?

    init() {}
    init(file: IntentFile, displayNumber: Int? = nil) {
        self.file = file
        self.displayNumber = displayNumber
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let controller = WallController.shared else {
            return .result(dialog: "岚映当前未在后台运行。")
        }
        guard let url = file.fileURL, url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            return .result(dialog: "请选择可读取的本地 MP4 或 MOV 视频文件。")
        }
        guard (try? await Movie(url: url)) != nil else {
            return .result(dialog: "无法播放「\(url.lastPathComponent)」，请选择有效的本地 MP4 或 MOV 视频。")
        }
        if let displayNumber {
            let idx = displayNumber - 1
            guard controller.slots.indices.contains(idx) else {
                return .result(dialog: "找不到编号为 \(displayNumber) 的显示器。")
            }
            controller.slots[idx].select(.file(url))
            return .result(dialog: "已为 \(displayNumber) 号显示器设置壁纸「\(url.lastPathComponent)」。")
        }
        for (i, slot) in controller.slots.enumerated() {
            slot.select(.file(url), recordInCatalog: i == 0)
        }
        return .result(dialog: "已应用壁纸「\(url.lastPathComponent)」。")
    }
}

struct MistWallFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "岚映专注模式策略"
    static let description: LocalizedStringResource? = "进入指定 macOS 专注模式（如工作、游戏或投屏演示）时自动暂停动态壁纸或优先使用节能副本。"

    // Neutral `false` defaults ensure macOS restores normal playback when Focus ends (`MistWallFocusFilter().perform()`).
    @Parameter(title: "专注期间暂停动态壁纸", default: false)
    var pausePlayback: Bool

    @Parameter(title: "优先切换至已有节能副本", default: false)
    var preferEconomy: Bool

    var displayRepresentation: DisplayRepresentation {
        let subtitle: LocalizedStringResource = pausePlayback ? "暂停全部动态壁纸" : (preferEconomy ? "优先使用节能副本" : "保持正常播放")
        return DisplayRepresentation(title: "岚映动态壁纸", subtitle: subtitle)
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
                "用 \(.applicationName) 切换下一张壁纸",
                "下一张 \(.applicationName) 动态壁纸"
            ],
            shortTitle: "下一张壁纸",
            systemImageName: "forward.end.fill"
        )
        AppShortcut(
            intent: ControlWallpaperPlaybackIntent(),
            phrases: [
                "切换 \(.applicationName) 播放状态",
                "暂停或继续 \(.applicationName)"
            ],
            shortTitle: "暂停/继续壁纸",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: SetEconomyWallpaperIntent(),
            phrases: [
                "开启 \(.applicationName) 节能模式"
            ],
            shortTitle: "壁纸节能副本",
            systemImageName: "leaf.fill"
        )
    }
}
