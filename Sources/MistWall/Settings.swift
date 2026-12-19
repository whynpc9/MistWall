import AppKit
import ColorSync
import UniformTypeIdentifiers
import WallpaperCore

enum RotationMode: String, Codable, Sendable, CaseIterable {
    case off = "单支循环"
    case favorites = "收藏轮播"
    case folder = "文件夹轮播"
}

enum MultiScreenSyncMode: String, Codable, Sendable, CaseIterable {
    case independent = "各屏独立"
    case linkedAdvance = "联动同切"
    case sharedClip = "多屏同片"

    @MainActor var helpText: String {
        switch self {
        case .independent: localized("Choose and rotate videos separately on each display.")
        case .linkedAdvance: localized("Advance each display’s rotation together, on a timer or manually.")
        case .sharedClip: localized("Play the same video on all displays and share one economy copy.")
        }
    }
}

struct CatalogEntry: Equatable, Codable, Identifiable, Sendable {
    var id: String
    var source: Source
    var bookmark: Data?
    var favorite: Bool
    var lastUsed: Double

    static func canonicalID(for source: Source) -> String {
        switch source {
        case .sample: "sample"
        case .file(let url): url.standardizedFileURL.path
        }
    }
}

struct RotationRule: Equatable, Codable, Sendable {
    var mode: RotationMode = .off
    var folderURL: URL? = nil
    var folderBookmark: Data? = nil
    var shuffle: Bool = false
    /// Minutes between automatic switches; `0` means switch only on display wake or manual trigger.
    var intervalMinutes: Int = 30

    var isActive: Bool { mode != .off }
}

enum WallpaperFolderScanner {
    private static let supportedExtensions: Set<String> = ["mp4", "mov", "m4v"]

    static func resolveFolder(_ rule: inout RotationRule) -> URL? {
        guard let url = rule.folderURL else { return nil }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
           !Source.isInTrash(url) {
            return url
        }
        if let bookmark = rule.folderBookmark {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), resolved.isFileURL,
               FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir),
               isDir.boolValue,
               !Source.isInTrash(resolved) {
                rule.folderURL = resolved
                rule.folderBookmark = Source.makeBookmark(for: resolved) ?? bookmark
                return resolved
            }
        }
        return nil
    }

    static func videos(in folderURL: URL) -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isHiddenKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        return items.filter { url in
            guard supportedExtensions.contains(url.pathExtension.lowercased()),
                  !Source.isInTrash(url),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else { return false }
            return true
        }.sorted { a, b in
            a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }
    }
}

enum MissingSourceReason: Equatable, Sendable {
    case volumeOffline(String)
    case fileMissing

    @MainActor var label: String {
        switch self {
        case .volumeOffline(let volume): localized("Waiting for drive “\(volume)”")
        case .fileMissing: localized("Original not found")
        }
    }
}

enum Source: Equatable, Codable {
    case sample
    case file(URL)

    var url: URL {
        switch self {
        case .sample: (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appending(path: "Dusk.mp4")
        case .file(let url): url
        }
    }

    @MainActor var label: String {
        switch self {
        case .sample: localized("Dusk on the Lake")
        case .file(let url): url.lastPathComponent
        }
    }

    static func makeBookmark(for url: URL) -> Data? {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    static func unmountedVolumeName(for url: URL) -> String? {
        guard url.isFileURL else { return nil }
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count >= 4, parts[1] == "Volumes" else { return nil }
        let volume = parts[2]
        let mountPath = "/Volumes/\(volume)"
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: mountPath, isDirectory: &isDir) || !isDir.boolValue {
            return volume
        }
        return nil
    }

    static func isInTrash(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path.contains("/.Trash/") || path.contains("/.Trashes/")
    }
}

struct Assignment: Equatable, Codable {
    var source: Source
    var sizing = Sizing.fill
    var paused = false
    var proxy: UUID?
    var useProxy = false
    var preset: EconomyPreset = .balanced
    var bookmark: Data? = nil
    /// Optional companion video automatically used while macOS is in Dark appearance.
    var darkSource: Source? = nil
    var darkBookmark: Data? = nil
    var darkProxy: UUID? = nil

    private enum CodingKeys: String, CodingKey {
        case source, sizing, paused, proxy, useProxy, preset, bookmark
        case darkSource, darkBookmark, darkProxy
    }

    init(source: Source, sizing: Sizing = .fill, paused: Bool = false,
         proxy: UUID? = nil, useProxy: Bool = false,
         preset: EconomyPreset = .balanced, bookmark: Data? = nil,
         darkSource: Source? = nil, darkBookmark: Data? = nil, darkProxy: UUID? = nil) {
        self.source = source
        self.sizing = sizing
        self.paused = paused
        self.proxy = proxy
        self.useProxy = useProxy
        self.preset = preset
        self.bookmark = bookmark
        self.darkSource = darkSource
        self.darkBookmark = darkBookmark
        self.darkProxy = darkProxy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decode(Source.self, forKey: .source)
        sizing = try c.decodeIfPresent(Sizing.self, forKey: .sizing) ?? .fill
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        proxy = try c.decodeIfPresent(UUID.self, forKey: .proxy)
        useProxy = try c.decodeIfPresent(Bool.self, forKey: .useProxy) ?? false
        preset = try c.decodeIfPresent(EconomyPreset.self, forKey: .preset) ?? .balanced
        bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
        darkSource = try c.decodeIfPresent(Source.self, forKey: .darkSource)
        darkBookmark = try c.decodeIfPresent(Data.self, forKey: .darkBookmark)
        darkProxy = try c.decodeIfPresent(UUID.self, forKey: .darkProxy)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(source, forKey: .source)
        try c.encode(sizing, forKey: .sizing)
        try c.encode(paused, forKey: .paused)
        try c.encodeIfPresent(proxy, forKey: .proxy)
        try c.encode(useProxy, forKey: .useProxy)
        if preset != .balanced {
            try c.encode(preset, forKey: .preset)
        }
        try c.encodeIfPresent(bookmark, forKey: .bookmark)
        try c.encodeIfPresent(darkSource, forKey: .darkSource)
        try c.encodeIfPresent(darkBookmark, forKey: .darkBookmark)
        try c.encodeIfPresent(darkProxy, forKey: .darkProxy)
    }

    var allProxyIDs: [UUID] {
        [proxy, darkProxy].compactMap { $0 }
    }

    func activeSource(darkAppearance: Bool) -> Source {
        if darkAppearance, let darkSource { return darkSource }
        return source
    }

    func usesDarkVariant(darkAppearance: Bool) -> Bool {
        darkAppearance && darkSource != nil
    }

    /// The movie, bookmark, and its cached copy travel together. Framing and pause are local to the display.
    func placed(on destination: Assignment?) -> Assignment {
        var result = self
        result.sizing = destination?.sizing ?? .fill
        result.paused = destination?.paused ?? false
        return result
    }
}

struct Settings: Equatable, Codable {
    var assignments: [String: Assignment] = [:]
    var pauseWhenCovered = true
    var pauseOnLowPower = true
    var pauseOnBattery = false
    var allPaused = false
    // Maps hardware identities to the original assignment keys, including v0.1 UUIDs.
    var screenKeys: [String: String]?
    var ambiguousHardware: Set<String>?
    // Maps `(sourceFingerprint|preset)` to a shared proxy UUID in `Copies/`.
    var sharedProxies: [String: UUID]?
    // Decoupled media pool (favorites & recent items) and per-display playlist rotation rules.
    var catalog: [CatalogEntry]?
    var rotations: [String: RotationRule]?
    var syncMode: MultiScreenSyncMode = .independent
    var crossfade: Bool = true
    var launchInBackground: Bool = false
    /// Strictly opt-in: syncs a static poster frame to macOS system desktop settings for Mission Control thumbnails.
    var syncStaticFrame: Bool = false
    var staticWallpaperBackups: [String: StaticWallpaperBackup]? = nil
    /// Strictly opt-in: resumes playback during Mission Control on visible desktop spaces at the cost of waking decoders.
    var playInMissionControl: Bool = false

    private enum CodingKeys: String, CodingKey {
        case assignments, pauseWhenCovered, pauseOnLowPower, pauseOnBattery, allPaused
        case screenKeys, ambiguousHardware, sharedProxies
        case catalog, rotations, syncMode, crossfade, launchInBackground
        case syncStaticFrame, staticWallpaperBackups, playInMissionControl
    }

    init(assignments: [String: Assignment] = [:], pauseWhenCovered: Bool = true,
         pauseOnLowPower: Bool = true, pauseOnBattery: Bool = false, allPaused: Bool = false,
         screenKeys: [String: String]? = nil, ambiguousHardware: Set<String>? = nil,
         sharedProxies: [String: UUID]? = nil, catalog: [CatalogEntry]? = nil,
         rotations: [String: RotationRule]? = nil, syncMode: MultiScreenSyncMode = .independent,
         crossfade: Bool = true, launchInBackground: Bool = false,
         syncStaticFrame: Bool = false, staticWallpaperBackups: [String: StaticWallpaperBackup]? = nil,
         playInMissionControl: Bool = false) {
        self.assignments = assignments
        self.pauseWhenCovered = pauseWhenCovered
        self.pauseOnLowPower = pauseOnLowPower
        self.pauseOnBattery = pauseOnBattery
        self.allPaused = allPaused
        self.screenKeys = screenKeys
        self.ambiguousHardware = ambiguousHardware
        self.sharedProxies = sharedProxies
        self.catalog = catalog
        self.rotations = rotations
        self.syncMode = syncMode
        self.crossfade = crossfade
        self.launchInBackground = launchInBackground
        self.syncStaticFrame = syncStaticFrame
        self.staticWallpaperBackups = staticWallpaperBackups
        self.playInMissionControl = playInMissionControl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assignments = try c.decodeIfPresent([String: Assignment].self, forKey: .assignments) ?? [:]
        pauseWhenCovered = try c.decodeIfPresent(Bool.self, forKey: .pauseWhenCovered) ?? true
        pauseOnLowPower = try c.decodeIfPresent(Bool.self, forKey: .pauseOnLowPower) ?? true
        pauseOnBattery = try c.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        allPaused = try c.decodeIfPresent(Bool.self, forKey: .allPaused) ?? false
        screenKeys = try c.decodeIfPresent([String: String].self, forKey: .screenKeys)
        ambiguousHardware = try c.decodeIfPresent(Set<String>.self, forKey: .ambiguousHardware)
        sharedProxies = try c.decodeIfPresent([String: UUID].self, forKey: .sharedProxies)
        catalog = try c.decodeIfPresent([CatalogEntry].self, forKey: .catalog)
        rotations = try c.decodeIfPresent([String: RotationRule].self, forKey: .rotations)
        syncMode = try c.decodeIfPresent(MultiScreenSyncMode.self, forKey: .syncMode) ?? .independent
        crossfade = try c.decodeIfPresent(Bool.self, forKey: .crossfade) ?? true
        launchInBackground = try c.decodeIfPresent(Bool.self, forKey: .launchInBackground) ?? false
        syncStaticFrame = try c.decodeIfPresent(Bool.self, forKey: .syncStaticFrame) ?? false
        staticWallpaperBackups = try c.decodeIfPresent([String: StaticWallpaperBackup].self, forKey: .staticWallpaperBackups)
        playInMissionControl = try c.decodeIfPresent(Bool.self, forKey: .playInMissionControl) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(assignments, forKey: .assignments)
        try c.encode(pauseWhenCovered, forKey: .pauseWhenCovered)
        try c.encode(pauseOnLowPower, forKey: .pauseOnLowPower)
        try c.encode(pauseOnBattery, forKey: .pauseOnBattery)
        try c.encode(allPaused, forKey: .allPaused)
        try c.encodeIfPresent(screenKeys, forKey: .screenKeys)
        try c.encodeIfPresent(ambiguousHardware, forKey: .ambiguousHardware)
        try c.encodeIfPresent(sharedProxies, forKey: .sharedProxies)
        if let catalog, !catalog.isEmpty {
            try c.encode(catalog, forKey: .catalog)
        }
        if let rotations, !rotations.isEmpty {
            try c.encode(rotations, forKey: .rotations)
        }
        if syncMode != .independent {
            try c.encode(syncMode, forKey: .syncMode)
        }
        if !crossfade {
            try c.encode(crossfade, forKey: .crossfade)
        }
        if launchInBackground {
            try c.encode(launchInBackground, forKey: .launchInBackground)
        }
        if syncStaticFrame {
            try c.encode(syncStaticFrame, forKey: .syncStaticFrame)
        }
        if let staticWallpaperBackups, !staticWallpaperBackups.isEmpty {
            try c.encode(staticWallpaperBackups, forKey: .staticWallpaperBackups)
        }
        if playInMissionControl {
            try c.encode(playInMissionControl, forKey: .playInMissionControl)
        }
    }

    static let maxRecentCatalogItems = 20

    mutating func recordCatalogUse(of source: Source, bookmark: Data? = nil, now: Double = Date().timeIntervalSince1970) {
        let id = CatalogEntry.canonicalID(for: source)
        var list = catalog ?? []
        if let idx = list.firstIndex(where: { $0.id == id }) {
            list[idx].source = source
            if let bookmark { list[idx].bookmark = bookmark }
            list[idx].lastUsed = now
        } else {
            let resolvedBookmark = bookmark ?? {
                if case .file(let url) = source { return Source.makeBookmark(for: url) }
                return nil
            }()
            list.append(CatalogEntry(id: id, source: source, bookmark: resolvedBookmark, favorite: false, lastUsed: now))
        }
        list = Self.trimmedCatalog(list)
        catalog = list.isEmpty ? nil : list
    }

    mutating func toggleFavorite(for source: Source, bookmark: Data? = nil, now: Double = Date().timeIntervalSince1970) -> Bool {
        let id = CatalogEntry.canonicalID(for: source)
        var list = catalog ?? []
        let newState: Bool
        if let idx = list.firstIndex(where: { $0.id == id }) {
            list[idx].favorite.toggle()
            list[idx].lastUsed = now
            if let bookmark { list[idx].bookmark = bookmark }
            newState = list[idx].favorite
        } else {
            let resolvedBookmark = bookmark ?? {
                if case .file(let url) = source { return Source.makeBookmark(for: url) }
                return nil
            }()
            list.append(CatalogEntry(id: id, source: source, bookmark: resolvedBookmark, favorite: true, lastUsed: now))
            newState = true
        }
        list = Self.trimmedCatalog(list)
        catalog = list.isEmpty ? nil : list
        return newState
    }

    func isFavorite(_ source: Source?) -> Bool {
        guard let source else { return false }
        let id = CatalogEntry.canonicalID(for: source)
        return catalog?.first(where: { $0.id == id })?.favorite == true
    }

    mutating func removeCatalogEntry(id: String) {
        guard var list = catalog else { return }
        list.removeAll { $0.id == id }
        catalog = list.isEmpty ? nil : list
    }

    private static func trimmedCatalog(_ entries: [CatalogEntry]) -> [CatalogEntry] {
        let favorites = entries.filter(\.favorite).sorted { $0.lastUsed > $1.lastUsed }
        let recents = entries.filter { !$0.favorite }.sorted { $0.lastUsed > $1.lastUsed }
            .prefix(maxRecentCatalogItems)
        return (favorites + recents).sorted { $0.lastUsed > $1.lastUsed }
    }

    mutating func bind(_ screens: [Monitor]) -> [Monitor] {
        var bindings = screenKeys ?? [:]
        let counts = Dictionary(grouping: screens.compactMap(\.hardwareID), by: { $0 })
        // Some docks duplicate the EDID. Do not promote a duplicate serial to a unique identity
        // simply because one of the two displays has been unplugged.
        var ambiguous = ambiguousHardware ?? []
        for (key, values) in counts where values.count > 1 {
            ambiguous.insert(key)
            bindings[key] = nil
        }
        if !ambiguous.isEmpty { ambiguousHardware = ambiguous }
        // Reserve even disconnected monitors' keys. A reused port must not overwrite their settings.
        let reserved = Set(bindings.values)
        var used: Set<String> = []
        let matched = screens.map { input -> Monitor in
            var screen = input
            let key = screen.hardwareID.flatMap { ambiguous.contains($0) ? nil : $0 }
            let known = key.flatMap { bindings[$0] }
            var candidate = known ?? screen.id
            if used.contains(candidate) || (known == nil && reserved.contains(candidate)) {
                candidate = key ?? "display-\(screen.id)"
                while used.contains(candidate) || reserved.contains(candidate) { candidate += "-" }
            }
            used.insert(candidate)
            if let key { bindings[key] = candidate }
            screen.id = candidate
            return screen
        }
        screenKeys = bindings.isEmpty ? nil : bindings
        return matched
    }

    static func proxyCacheKey(for source: Source, preset: EconomyPreset) -> String? {
        switch source {
        case .sample:
            return "sample|\(preset.cacheTag)"
        case .file(let url):
            guard FileManager.default.isReadableFile(atPath: url.path), !Source.isInTrash(url) else {
                return nil
            }
            return "\(PosterCache.sourceFingerprint(for: url))|\(preset.cacheTag)"
        }
    }
}

struct ResolvedPlaybackTarget: Equatable {
    let playbackURL: URL
    let sourceAvailable: Bool
    let usingOfflineProxyFallback: Bool
    let missingReason: MissingSourceReason?
    let healedSource: Bool
}

struct SettingsFiles {
    let root: URL
    var settingsURL: URL { root.appending(path: "settings.json") }
    var copies: URL { root.appending(path: "Copies", directoryHint: .isDirectory) }

    func load() throws -> Settings {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return .init() }
        return try JSONDecoder().decode(Settings.self, from: Data(contentsOf: settingsURL))
    }

    func save(_ settings: Settings) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(settings).write(to: settingsURL, options: .atomic)
    }

    func copyURL(_ id: UUID) -> URL { copies.appending(path: id.uuidString + ".mov") }

    func copySizeBytes(_ id: UUID?) -> Int64? {
        guard let id else { return nil }
        let url = copyURL(id)
        guard FileManager.default.isReadableFile(atPath: url.path),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return Int64(size)
    }

    func totalCopiesBytes() -> Int64 {
        let urls = try? FileManager.default.contentsOfDirectory(
            at: copies,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        )
        var total: Int64 = 0
        for url in urls ?? [] where url.pathExtension == "mov" {
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func removeCopy(_ id: UUID?) {
        if let id { try? FileManager.default.removeItem(at: copyURL(id)) }
    }

    /// Removes a copy file only when no screen assignment (online or offline, light or dark) or in-flight lease references it.
    func releaseCopy(_ id: UUID?, activeLeases: Set<UUID> = [], keeping settings: inout Settings) {
        guard let id else { return }
        if activeLeases.contains(id) { return }
        let referenced = settings.assignments.values.contains { $0.proxy == id || $0.darkProxy == id }
        guard !referenced else { return }
        removeCopy(id)
        if var map = settings.sharedProxies {
            for (key, value) in map where value == id {
                map.removeValue(forKey: key)
            }
            settings.sharedProxies = map.isEmpty ? nil : map
        }
    }

    /// Finds an existing readable proxy UUID already generated for the exact same source file and preset.
    func findSharedProxy(for source: Source, preset: EconomyPreset, in settings: Settings) -> UUID? {
        if let key = Settings.proxyCacheKey(for: source, preset: preset),
           let id = settings.sharedProxies?[key],
           FileManager.default.isReadableFile(atPath: copyURL(id).path) {
            return id
        }
        let targetURL = source.url.standardizedFileURL
        for item in settings.assignments.values where item.preset == preset {
            if item.source.url.standardizedFileURL == targetURL,
               let id = item.proxy,
               FileManager.default.isReadableFile(atPath: copyURL(id).path) {
                return id
            }
            if let dark = item.darkSource,
               dark.url.standardizedFileURL == targetURL,
               let id = item.darkProxy,
               FileManager.default.isReadableFile(atPath: copyURL(id).path) {
                return id
            }
        }
        return nil
    }

    // Recover space after an interrupted export, preserving assignments for unplugged screens (both light & dark variants).
    func removeAbandonedCopies(keeping settings: Settings) {
        let inUse = Set(settings.assignments.values.flatMap(\.allProxyIDs))
        let urls = try? FileManager.default.contentsOfDirectory(at: copies,
                                                               includingPropertiesForKeys: [.isRegularFileKey])
        for url in urls ?? [] where url.pathExtension == "mov" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  !inUse.contains(id),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            removeCopy(id)
        }
    }

    func resolve(_ assignment: inout Assignment) -> URL {
        resolveTarget(&assignment, darkAppearance: false).playbackURL
    }

    /// Resolves proxy availability, heals moved files via bookmark data, and detects offline external volumes
    /// for whichever variant (light primary or dark companion) is active for `darkAppearance`.
    func resolveTarget(_ assignment: inout Assignment, darkAppearance: Bool = false) -> ResolvedPlaybackTarget {
        let useDark = assignment.usesDarkVariant(darkAppearance: darkAppearance)
        var activeSource = useDark ? (assignment.darkSource ?? assignment.source) : assignment.source
        var activeBookmark = useDark ? assignment.darkBookmark : assignment.bookmark
        var activeProxyID = useDark ? assignment.darkProxy : assignment.proxy

        var healed = false
        var sourceReadable = false
        var missing: MissingSourceReason?

        switch activeSource {
        case .sample:
            sourceReadable = FileManager.default.isReadableFile(atPath: activeSource.url.path)
            if !sourceReadable { missing = .fileMissing }
        case .file(let currentURL):
            if FileManager.default.isReadableFile(atPath: currentURL.path) && !Source.isInTrash(currentURL) {
                sourceReadable = true
            } else if let volume = Source.unmountedVolumeName(for: currentURL) {
                missing = .volumeOffline(volume)
            } else if let bookmark = activeBookmark {
                var stale = false
                if let resolved = try? URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withoutUI, .withoutMounting],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                ), resolved.isFileURL,
                   FileManager.default.isReadableFile(atPath: resolved.path),
                   !Source.isInTrash(resolved) {
                    activeSource = .file(resolved)
                    activeBookmark = Source.makeBookmark(for: resolved) ?? bookmark
                    sourceReadable = true
                    healed = true
                } else if let volume = Source.unmountedVolumeName(for: currentURL) {
                    missing = .volumeOffline(volume)
                } else {
                    missing = .fileMissing
                }
            } else {
                missing = .fileMissing
            }
        }

        if healed {
            if useDark {
                assignment.darkSource = activeSource
                assignment.darkBookmark = activeBookmark
            } else {
                assignment.source = activeSource
                assignment.bookmark = activeBookmark
            }
        }

        var proxyURL: URL?
        if let id = activeProxyID {
            let candidate = copyURL(id)
            if FileManager.default.isReadableFile(atPath: candidate.path) {
                proxyURL = candidate
            } else {
                activeProxyID = nil
                if useDark {
                    assignment.darkProxy = nil
                } else {
                    assignment.proxy = nil
                    assignment.useProxy = false
                }
            }
        }

        if let proxyURL {
            if assignment.useProxy {
                return ResolvedPlaybackTarget(
                    playbackURL: proxyURL,
                    sourceAvailable: sourceReadable,
                    usingOfflineProxyFallback: false,
                    missingReason: missing,
                    healedSource: healed
                )
            }
            if !sourceReadable {
                return ResolvedPlaybackTarget(
                    playbackURL: proxyURL,
                    sourceAvailable: false,
                    usingOfflineProxyFallback: true,
                    missingReason: missing,
                    healedSource: healed
                )
            }
        }

        return ResolvedPlaybackTarget(
            playbackURL: activeSource.url,
            sourceAvailable: sourceReadable,
            usingOfflineProxyFallback: false,
            missingReason: missing,
            healedSource: healed
        )
    }
}

/// Deduplicates in-flight economy exports and tracks in-flight proxy leases so shared copies are never deleted mid-load.
@MainActor final class EconomyExportCoordinator {
    private final class Job {
        let id: UUID
        var subscribers: [UUID: (Double) -> Void] = [:]
        var leasedSubscribers: Set<UUID> = []
        var latestProgress: Double = 0
        var completed = false
        var task: Task<UUID, Error>?
        init(id: UUID) { self.id = id }
    }

    private var jobs: [String: Job] = [:]
    private var jobsByID: [UUID: Job] = [:]
    private var leases: [UUID: Int] = [:]
    var onLeaseReleased: ((UUID) -> Void)?

    var leasedIDs: Set<UUID> { Set(leases.keys) }

    func acquireLease(_ id: UUID?) {
        guard let id else { return }
        leases[id, default: 0] += 1
    }

    func releaseLease(_ id: UUID?) {
        guard let id, let current = leases[id] else { return }
        if current <= 1 {
            leases.removeValue(forKey: id)
            onLeaseReleased?(id)
        } else {
            leases[id] = current - 1
        }
    }

    /// Exports or joins an in-flight export and returns a proxy UUID with an already-acquired lease for the caller.
    func export(
        key: String?,
        sourceURL: URL,
        preset: EconomyPreset,
        files: SettingsFiles,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws -> UUID {
        guard let key else {
            let movie = try await Movie(url: sourceURL)
            let id = UUID()
            try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)
            let dest = files.copyURL(id)
            do {
                try await movie.exportEconomy(to: dest, preset: preset, progress: onProgress)
                try Task.checkCancellation()
                acquireLease(id)
                return id
            } catch {
                files.removeCopy(id)
                throw error
            }
        }

        let subscriberID = UUID()
        if let existing = jobs[key] {
            existing.subscribers[subscriberID] = onProgress
            onProgress(existing.latestProgress)
            guard let task = existing.task else { throw MovieError.exportUnavailable }
            return try await awaitJob(jobID: existing.id, key: key, subscriberID: subscriberID, task: task, files: files)
        }

        let id = UUID()
        let job = Job(id: id)
        job.subscribers[subscriberID] = onProgress
        jobs[key] = job
        jobsByID[id] = job

        let task = Task<UUID, Error> { @MainActor [weak self, job] in
            defer {
                if self?.jobs[key] === job {
                    self?.jobs.removeValue(forKey: key)
                }
            }
            do {
                let movie = try await Movie(url: sourceURL)
                try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)
                try await movie.exportEconomy(to: files.copyURL(id), preset: preset) { [weak job] value in
                    guard let job else { return }
                    job.latestProgress = value
                    for callback in job.subscribers.values {
                        callback(value)
                    }
                }
                try Task.checkCancellation()
                guard let self, !job.subscribers.isEmpty else {
                    self?.jobsByID.removeValue(forKey: id)
                    files.removeCopy(id)
                    throw CancellationError()
                }
                job.completed = true
                for sub in job.subscribers.keys {
                    job.leasedSubscribers.insert(sub)
                    self.acquireLease(id)
                }
                return id
            } catch {
                self?.jobsByID.removeValue(forKey: id)
                files.removeCopy(id)
                throw error
            }
        }
        job.task = task

        return try await awaitJob(jobID: id, key: key, subscriberID: subscriberID, task: task, files: files)
    }

    private func awaitJob(
        jobID: UUID,
        key: String,
        subscriberID: UUID,
        task: Task<UUID, Error>,
        files: SettingsFiles
    ) async throws -> UUID {
        try await withTaskCancellationHandler {
            let resultID = try await task.value
            let hadPreacquired = jobsByID[jobID]?.leasedSubscribers.remove(subscriberID) != nil
            cleanupCompletedJobRecord(jobID)
            if Task.isCancelled {
                if hadPreacquired { releaseLease(resultID) }
                throw CancellationError()
            }
            if !hadPreacquired { acquireLease(resultID) }
            return resultID
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.unsubscribe(subscriberID, jobID: jobID, key: key, files: files)
            }
        }
    }

    private func cleanupCompletedJobRecord(_ jobID: UUID) {
        if let job = jobsByID[jobID], job.completed && job.leasedSubscribers.isEmpty {
            jobsByID.removeValue(forKey: jobID)
        }
    }

    private func unsubscribe(_ subscriber: UUID, jobID: UUID, key: String, files: SettingsFiles) {
        guard let job = jobsByID[jobID] else { return }
        job.subscribers.removeValue(forKey: subscriber)
        if job.leasedSubscribers.remove(subscriber) != nil {
            releaseLease(job.id)
        }
        cleanupCompletedJobRecord(jobID)
        if !job.completed && job.subscribers.isEmpty {
            job.task?.cancel()
            files.removeCopy(job.id)
            jobsByID.removeValue(forKey: jobID)
            if jobs[key] === job {
                jobs.removeValue(forKey: key)
            }
        }
    }
}

struct Monitor: Identifiable, Equatable {
    var id: String
    let name: String
    let frame: CGRect
    let visibleFrame: CGRect
    let pixels: CGSize
    let builtIn: Bool
    var hardwareID: String?
    var isMain = false
    var displayID: UInt32 = 0

    init(id: String, name: String, frame: CGRect, visibleFrame: CGRect? = nil, pixels: CGSize,
         builtIn: Bool, hardwareID: String? = nil, isMain: Bool = false, displayID: UInt32 = 0) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.pixels = pixels
        self.builtIn = builtIn
        self.hardwareID = hardwareID
        self.isMain = isMain
        self.displayID = displayID
    }

    static func hardwareKey(vendor: UInt32, model: UInt32, serial: UInt32) -> String? {
        guard vendor != 0, model != 0 else { return nil }
        if serial != 0 && serial != UInt32.max { return "panel-\(vendor)-\(model)-\(serial)" }
        // Portable displays may advertise no serial at all. Bind by model only while unambiguous.
        return "model-\(vendor)-\(model)"
    }

    @MainActor static func connected(knownKeys: Set<String> = []) -> [Monitor] {
        let screens = NSScreen.screens
        let ids = screens.map { ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
        let keys = ids.map { id -> String in
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "display-\(id)" }
            return CFUUIDCreateString(nil, uuid) as String
        }
        return screens.indices.map { i in
            let screen = screens[i]
            let id = ids[i]
            let size = screen.convertRectToBacking(CGRect(origin: .zero, size: screen.frame.size)).size
            let hardware = hardwareKey(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                                       serial: CGDisplaySerialNumber(id))
            return Monitor(id: uniqueKey(keys[i], among: keys, display: id, knownKeys: knownKeys),
                           name: screen.localizedName, frame: screen.frame, visibleFrame: screen.visibleFrame,
                           pixels: size, builtIn: CGDisplayIsBuiltin(id) != 0, hardwareID: hardware,
                           isMain: CGDisplayIsMain(id) != 0, displayID: id)
        }
    }

    // Some identical displays expose the same EDID. Never let them share one live player.
    static func uniqueKey(_ key: String, among keys: [String], display: UInt32, knownKeys: Set<String> = []) -> String {
        let variant = "\(key)-\(display)"
        // Keep the same assignment when one of a pair of indistinguishable displays is unplugged.
        return knownKeys.contains(variant) || keys.filter { $0 == key }.count > 1 ? variant : key
    }
}
