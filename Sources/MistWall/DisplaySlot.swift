import AppKit
import Observation
import WallpaperCore

@Observable @MainActor final class DisplaySlot: Identifiable {
    nonisolated let id: String
    var monitor: Monitor {
        didSet {
            player?.update(frame: monitor.frame)
            pending?.update(frame: monitor.frame)
            retiring.forEach { $0.update(frame: monitor.frame) }
        }
    }
    private(set) var assignment: Assignment?
    /// Metadata of the currently active playback stream (original or economy proxy).
    private(set) var info: MovieInfo?
    /// Metadata of the original source video when accessible, preserved even while playing a proxy.
    private(set) var sourceInfo: MovieInfo?
    private(set) var currentURL: URL?
    private(set) var reason: PauseReason?
    private(set) var missingReason: MissingSourceReason?
    private(set) var usingOfflineProxyFallback = false
    private(set) var loading = false
    private(set) var progress: Double?
    var error: String?

    var onChange: ((Assignment?) -> Void)?
    /// Resolves an existing shared proxy UUID for `(source, preset)` across all configured displays.
    var lookupSharedProxy: ((Source, EconomyPreset) -> UUID?)?
    /// Registers a newly exported proxy UUID for `(source, preset)` and releases replaced proxy UUIDs safely.
    var onProxyUpdated: ((_ cacheKey: String?, _ newID: UUID?, _ oldID: UUID?) -> Void)?
    /// Notifies the controller when the user explicitly picked or relocated a source so it can be recorded in the media catalog.
    var onUserSelectedSource: ((Source, Data?) -> Void)?
    /// Fired whenever a new playback stream (`currentURL`) is installed (including Light/Dark appearance flips).
    var onPlaybackInstalled: (() -> Void)?
    /// Fired when WindowServer changes the desktop window's occlusion visibility state.
    var onWindowVisibilityChanged: ((Bool) -> Void)?
    var crossfadeEnabled = true
    private(set) var darkAppearance = false

    @ObservationIgnored private let files: SettingsFiles
    @ObservationIgnored private let exporter: EconomyExportCoordinator
    @ObservationIgnored private(set) var player: DesktopPlayer?
    @ObservationIgnored private var pending: DesktopPlayer?
    @ObservationIgnored private var retiring: [DesktopPlayer] = []
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var policy = PlaybackPolicy()
    @ObservationIgnored private var occluded = false
    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private var leasedProxies: Set<UUID> = []

    init(monitor: Monitor, files: SettingsFiles, exporter: EconomyExportCoordinator = EconomyExportCoordinator()) {
        self.id = monitor.id
        self.monitor = monitor
        self.files = files
        self.exporter = exporter
    }

    var status: String {
        if loading { return localized("Loading") }
        if info == nil {
            if let missingReason { return missingReason.label }
            return assignment == nil ? localized("System Wallpaper") : localized("Can’t play")
        }
        if let reason {
            return player?.isHibernated == true ? localized("\(reason.title) · Sleeping") : reason.title
        }
        if usingOfflineProxyFallback { return localized("Original offline · Playing copy") }
        return localized("Playing")
    }

    var activeSource: Source? {
        assignment?.activeSource(darkAppearance: darkAppearance)
    }

    var activeProxyID: UUID? {
        guard let item = assignment else { return nil }
        return item.usesDarkVariant(darkAppearance: darkAppearance) ? item.darkProxy : item.proxy
    }

    var proxyFileBytes: Int64? {
        files.copySizeBytes(activeProxyID)
    }

    var playingProxy: Bool {
        guard let id = activeProxyID, let currentURL else { return false }
        return currentURL.standardizedFileURL == files.copyURL(id).standardizedFileURL
    }

    func apply(_ policy: PlaybackPolicy) {
        self.policy = policy
        player?.configure(policy, paused: assignment?.paused ?? false)
        pending?.configure(policy, paused: assignment?.paused ?? false)
    }

    var isOccluded: Bool { occluded }

    func setOccluded(_ occluded: Bool) {
        guard self.occluded != occluded else { return }
        self.occluded = occluded
        player?.setOccluded(occluded)
        pending?.setOccluded(occluded)
    }

    var canTransfer: Bool {
        !loading && progress == nil && (assignment == nil || player != nil || missingReason != nil)
    }

    private struct Content {
        let player: DesktopPlayer?
        let info: MovieInfo?
        let sourceInfo: MovieInfo?
        let url: URL?
        let missingReason: MissingSourceReason?
        let usingOfflineProxyFallback: Bool
    }

    private var content: Content {
        Content(
            player: player,
            info: info,
            sourceInfo: sourceInfo,
            url: currentURL,
            missingReason: missingReason,
            usingOfflineProxyFallback: usingOfflineProxyFallback
        )
    }

    /// Reposition both existing windows in a single main-thread turn. No seeks, reloads or cache eviction.
    func exchange(with other: DisplaySlot, local: Assignment?, remote: Assignment?) {
        finishRetiringTransitions()
        other.finishRetiringTransitions()
        let left = content
        let right = other.content
        left.player?.onReason = nil
        left.player?.onWindowVisibilityChanged = nil
        right.player?.onReason = nil
        right.player?.onWindowVisibilityChanged = nil
        adopt(right, assignment: local)
        other.adopt(left, assignment: remote)
    }

    private func finishRetiringTransitions() {
        retiring.forEach { $0.stop() }
        retiring.removeAll()
        player?.fadeIn(duration: 0)
    }

    private func adopt(_ content: Content, assignment: Assignment?) {
        player = content.player
        info = content.info
        sourceInfo = content.sourceInfo
        currentURL = content.url
        missingReason = content.missingReason
        usingOfflineProxyFallback = content.usingOfflineProxyFallback
        self.assignment = assignment
        reason = nil
        error = nil
        guard let player, let assignment else { return }
        player.update(frame: monitor.frame)
        player.setSizing(assignment.sizing)
        player.setOccluded(occluded)
        player.onReason = { [weak self] in self?.reason = $0 }
        player.onWindowVisibilityChanged = { [weak self] visible in
            self?.onWindowVisibilityChanged?(visible)
        }
        player.onFailure = { [weak self, weak player] in
            guard let self, let player, self.player === player else { return }
            player.stop()
            self.player = nil
            self.info = nil
            self.currentURL = nil
            self.error = MovieError.playback.localizedDescription
        }
        apply(policy)
    }

    func restore(_ saved: Assignment) {
        assignment = saved
        load(saved, userInitiated: false)
    }

    func setDarkAppearance(_ isDark: Bool) {
        guard darkAppearance != isDark else { return }
        darkAppearance = isDark
        guard let saved = assignment, saved.darkSource != nil else { return }
        load(saved, userInitiated: false)
    }

    func setDarkSource(_ dark: Source?) {
        guard var next = assignment else { return }
        let oldDarkProxy = next.darkProxy
        if let dark {
            let bookmark: Data? = switch dark {
            case .sample: nil
            case .file(let url): Source.makeBookmark(for: url)
            }
            next.darkSource = dark
            next.darkBookmark = bookmark
            next.darkProxy = lookupSharedProxy?(dark, next.preset)
            onUserSelectedSource?(dark, bookmark)
        } else {
            next.darkSource = nil
            next.darkBookmark = nil
            next.darkProxy = nil
        }

        if darkAppearance {
            let needsGen = next.usesDarkVariant(darkAppearance: true) && next.useProxy && next.darkProxy == nil
            load(next, generate: needsGen, userInitiated: true)
        } else {
            assignment = next
            onChange?(next)
            if oldDarkProxy != next.darkProxy {
                onProxyUpdated?(nil, next.darkProxy, oldDarkProxy)
            }
        }
    }

    /// Retries restoring offline or fallback slots when an external volume mounts or unmounts.
    func refreshVolumeAvailability() {
        guard let saved = assignment, !loading, progress == nil else { return }
        let needsRetry = missingReason != nil || usingOfflineProxyFallback ||
            (currentURL != nil && !FileManager.default.isReadableFile(atPath: currentURL!.path))
        guard needsRetry else { return }
        load(saved, userInitiated: false)
    }

    func select(_ source: Source, recordInCatalog: Bool = true, preserveCompanionVariant: Bool = false) {
        let bookmark: Data? = switch source {
        case .sample: nil
        case .file(let url): Source.makeBookmark(for: url)
        }
        let preset = assignment?.preset ?? .balanced
        let shared = lookupSharedProxy?(source, preset)
        if preserveCompanionVariant, let current = assignment, current.darkSource != nil {
            if current.usesDarkVariant(darkAppearance: darkAppearance) {
                var next = current
                next.darkSource = source
                next.darkBookmark = bookmark
                next.darkProxy = shared
                load(next, userInitiated: true, recordCatalogOnInstall: recordInCatalog)
                return
            } else {
                var next = current
                next.source = source
                next.bookmark = bookmark
                next.proxy = shared
                if shared == nil && current.darkProxy == nil {
                    next.useProxy = false
                }
                load(next, userInitiated: true, recordCatalogOnInstall: recordInCatalog)
                return
            }
        }
        // Preserve economy preference when rotating/switching if a shared proxy already exists for the target clip.
        let keepEconomy = (assignment?.useProxy == true) && (shared != nil)
        load(
            Assignment(
                source: source,
                sizing: assignment?.sizing ?? .fill,
                paused: assignment?.paused ?? false,
                proxy: shared,
                useProxy: keepEconomy,
                preset: preset,
                bookmark: bookmark
            ),
            userInitiated: true,
            recordCatalogOnInstall: recordInCatalog
        )
    }

    /// Relocates a missing original video file for whichever variant (light or dark) is currently active, preserving the other variant.
    func relocate(to url: URL) {
        let source = Source.file(url)
        let bookmark = Source.makeBookmark(for: url)
        let preset = assignment?.preset ?? .balanced
        let shared = lookupSharedProxy?(source, preset)
        if var current = assignment, current.usesDarkVariant(darkAppearance: darkAppearance) {
            current.darkSource = source
            current.darkBookmark = bookmark
            current.darkProxy = shared
            load(current, userInitiated: true, recordCatalogOnInstall: true)
            return
        }
        let next = Assignment(
            source: source,
            sizing: assignment?.sizing ?? .fill,
            paused: assignment?.paused ?? false,
            proxy: shared,
            useProxy: (shared != nil || assignment?.darkProxy != nil) ? (assignment?.useProxy ?? false) : false,
            preset: preset,
            bookmark: bookmark,
            darkSource: assignment?.darkSource,
            darkBookmark: assignment?.darkBookmark,
            darkProxy: assignment?.darkProxy
        )
        load(next, userInitiated: true, recordCatalogOnInstall: true)
    }

    func setPaused(_ paused: Bool) {
        assignment?.paused = paused
        apply(policy)
        onChange?(assignment)
    }

    func setSizing(_ sizing: Sizing) {
        assignment?.sizing = sizing
        player?.setSizing(sizing)
        onChange?(assignment)
    }

    func useEconomy(_ enabled: Bool) {
        guard var next = assignment else { return }
        let useDark = next.usesDarkVariant(darkAppearance: darkAppearance)
        let currentSource = next.activeSource(darkAppearance: darkAppearance)
        if enabled {
            if useDark {
                if next.darkProxy == nil, let shared = lookupSharedProxy?(currentSource, next.preset) {
                    next.darkProxy = shared
                }
            } else if next.proxy == nil, let shared = lookupSharedProxy?(currentSource, next.preset) {
                next.proxy = shared
            }
        }
        next.useProxy = enabled
        let currentProxy = useDark ? next.darkProxy : next.proxy
        load(next, generate: enabled && currentProxy == nil, userInitiated: true)
    }

    func setEconomyPreset(_ preset: EconomyPreset) {
        guard var next = assignment, next.preset != preset else { return }
        let useDark = next.usesDarkVariant(darkAppearance: darkAppearance)
        let activeSrc = next.activeSource(darkAppearance: darkAppearance)
        let sharedActive = lookupSharedProxy?(activeSrc, preset)
        let sourceReadable = FileManager.default.isReadableFile(atPath: activeSrc.url.path) && !Source.isInTrash(activeSrc.url)
        if usingOfflineProxyFallback || !sourceReadable {
            guard let sharedActive else {
                error = localized("The original is offline. Choose a preset with an existing copy.")
                return
            }
            next.preset = preset
            if useDark { next.darkProxy = sharedActive } else { next.proxy = sharedActive }
            load(next, generate: false, userInitiated: true)
            return
        }
        let oldLightProxy = assignment?.proxy
        let oldDarkProxy = assignment?.darkProxy
        next.preset = preset
        next.proxy = lookupSharedProxy?(next.source, preset)
        if let dark = next.darkSource {
            next.darkProxy = lookupSharedProxy?(dark, preset)
        }
        let targetProxy = useDark ? next.darkProxy : next.proxy
        if next.useProxy {
            load(next, generate: targetProxy == nil, userInitiated: true)
        } else {
            assignment = next
            onChange?(next)
            if oldLightProxy != next.proxy {
                onProxyUpdated?(nil, next.proxy, oldLightProxy)
            }
            if oldDarkProxy != next.darkProxy {
                onProxyUpdated?(nil, next.darkProxy, oldDarkProxy)
            }
        }
    }

    /// Removes the economy proxy for the active variant and switches back to the original file without clearing the wallpaper.
    func removeEconomyCopy() {
        guard var next = assignment else { return }
        let useDark = next.usesDarkVariant(darkAppearance: darkAppearance)
        let activeProxy = useDark ? next.darkProxy : next.proxy
        guard activeProxy != nil else { return }
        let activeSrc = next.activeSource(darkAppearance: darkAppearance)
        guard !usingOfflineProxyFallback,
              FileManager.default.isReadableFile(atPath: activeSrc.url.path),
              !Source.isInTrash(activeSrc.url) else {
            error = localized("The original is offline. The local copy is still in use and can’t be deleted.")
            return
        }
        if useDark {
            next.darkProxy = nil
        } else {
            next.proxy = nil
        }
        next.useProxy = false
        load(next, generate: false, userInitiated: true)
    }

    func clear() {
        let oldLight = assignment?.proxy
        let oldDark = assignment?.darkProxy
        stopPlayback()
        assignment = nil
        missingReason = nil
        usingOfflineProxyFallback = false
        sourceInfo = nil
        error = nil
        onChange?(nil)
        if let onProxyUpdated {
            onProxyUpdated(nil, nil, oldLight)
            if oldDark != oldLight {
                onProxyUpdated(nil, nil, oldDark)
            }
        } else {
            files.removeCopy(oldLight)
            files.removeCopy(oldDark)
        }
    }

    private func retainProxyLease(_ id: UUID?) {
        guard let id, !leasedProxies.contains(id) else { return }
        exporter.acquireLease(id)
        leasedProxies.insert(id)
    }

    private func adoptPreacquiredLease(_ id: UUID) {
        if leasedProxies.contains(id) {
            // Slot already holds a lease for this UUID; drop the extra lease returned by `exporter.export`.
            exporter.releaseLease(id)
        } else {
            leasedProxies.insert(id)
        }
    }

    private func releaseAllProxyLeases() {
        guard !leasedProxies.isEmpty else { return }
        let held = leasedProxies
        leasedProxies.removeAll()
        for id in held {
            exporter.releaseLease(id)
        }
    }

    func cancel() {
        loadGeneration &+= 1
        work?.cancel()
        work = nil
        timeout?.cancel()
        timeout = nil
        pending?.stop()
        pending = nil
        loading = false
        progress = nil
        releaseAllProxyLeases()
    }

    func disconnect() {
        onChange = nil
        lookupSharedProxy = nil
        onProxyUpdated = nil
        onUserSelectedSource = nil
        onPlaybackInstalled = nil
        onWindowVisibilityChanged = nil
        stopPlayback()
    }

    private func stopPlayback() {
        cancel()
        retiring.forEach { $0.stop() }
        retiring.removeAll()
        player?.stop()
        player = nil
        info = nil
        sourceInfo = nil
        currentURL = nil
        reason = nil
        missingReason = nil
        usingOfflineProxyFallback = false
    }

    private func load(_ requested: Assignment, generate: Bool = false, userInitiated: Bool, recordCatalogOnInstall: Bool = false) {
        cancel()
        loadGeneration &+= 1
        let token = loadGeneration
        let isDark = darkAppearance
        let useDark = requested.usesDarkVariant(darkAppearance: isDark)
        // Lease any pre-resolved proxy synchronously before yielding so concurrent slot clearing cannot delete it.
        retainProxyLease(requested.proxy)
        retainProxyLease(requested.darkProxy)
        error = nil
        loading = !generate
        progress = generate ? 0 : nil
        work = Task { [weak self] in
            guard let self, self.loadGeneration == token else { return }
            var next = requested
            var cacheKey: String?
            do {
                let target = files.resolveTarget(&next, darkAppearance: isDark)
                retainProxyLease(next.proxy)
                retainProxyLease(next.darkProxy)
                var playbackURL = target.playbackURL
                let activeSource = next.activeSource(darkAppearance: isDark)
                let activeProxy = useDark ? next.darkProxy : next.proxy

                if !target.sourceAvailable && !target.usingOfflineProxyFallback && activeProxy == nil {
                    guard self.loadGeneration == token, !Task.isCancelled else { return }
                    loading = false
                    progress = nil
                    releaseAllProxyLeases()
                    if !userInitiated && self.assignment != nil {
                        player?.stop()
                        player = nil
                        info = nil
                        sourceInfo = nil
                        currentURL = nil
                        reason = nil
                        usingOfflineProxyFallback = false
                        missingReason = target.missingReason ?? .fileMissing
                        if target.healedSource { onChange?(next) }
                        return
                    }
                    throw MovieError.missing
                }

                var originalMovie: Movie?
                if target.sourceAvailable {
                    originalMovie = try? await Movie(url: activeSource.url)
                }
                guard self.loadGeneration == token, !Task.isCancelled else { return }

                let shouldGenerateActiveProxy = generate || (
                    next.useProxy &&
                    activeProxy == nil &&
                    originalMovie?.info.needsProxy(for: next.preset) == true
                )

                if shouldGenerateActiveProxy {
                    guard target.sourceAvailable else { throw MovieError.missing }
                    if let shared = lookupSharedProxy?(activeSource, next.preset) {
                        retainProxyLease(shared)
                        if useDark { next.darkProxy = shared } else { next.proxy = shared }
                        playbackURL = files.copyURL(shared)
                    } else {
                        cacheKey = Settings.proxyCacheKey(for: activeSource, preset: next.preset)
                        let exportedID = try await exporter.export(
                            key: cacheKey,
                            sourceURL: activeSource.url,
                            preset: next.preset,
                            files: files
                        ) { [weak self] value in
                            guard let self, self.loadGeneration == token else { return }
                            self.progress = value
                        }
                        if self.loadGeneration != token || Task.isCancelled {
                            exporter.releaseLease(exportedID)
                            return
                        }
                        adoptPreacquiredLease(exportedID)
                        if useDark { next.darkProxy = exportedID } else { next.proxy = exportedID }
                        playbackURL = files.copyURL(exportedID)
                    }
                    next.useProxy = true
                }

                let movie: Movie
                if let originalMovie, playbackURL.standardizedFileURL == activeSource.url.standardizedFileURL {
                    movie = originalMovie
                } else {
                    movie = try await Movie(url: playbackURL)
                }
                guard self.loadGeneration == token, !Task.isCancelled else { return }
                progress = nil
                loading = true
                install(
                    movie,
                    next,
                    token: token,
                    usedDarkVariant: useDark,
                    originalInfo: originalMovie?.info ?? (next.useProxy || target.usingOfflineProxyFallback ? self.sourceInfo : movie.info),
                    missingReason: target.sourceAvailable ? nil : target.missingReason,
                    offlineFallback: !generate && target.usingOfflineProxyFallback,
                    cacheKey: cacheKey,
                    recordCatalog: recordCatalogOnInstall
                )
            } catch {
                guard self.loadGeneration == token, !Task.isCancelled else { return }
                cancel()
                if userInitiated {
                    self.error = error.localizedDescription
                } else {
                    self.missingReason = .fileMissing
                }
            }
        }
    }

    // Keep the old layer visible until the replacement has decoded its first frame, optionally crossfading smoothly.
    private func install(
        _ movie: Movie,
        _ next: Assignment,
        token: UInt64,
        usedDarkVariant: Bool,
        originalInfo: MovieInfo?,
        missingReason: MissingSourceReason?,
        offlineFallback: Bool,
        cacheKey: String?,
        recordCatalog: Bool
    ) {
        let shouldFade = crossfadeEnabled && self.player != nil && self.reason == nil
        let candidate = DesktopPlayer(
            movie: movie,
            frame: monitor.frame,
            sizing: next.sizing,
            startsTransparent: shouldFade
        )
        pending = candidate
        candidate.setOccluded(occluded)
        candidate.configure(policy, paused: next.paused)
        candidate.onReady = { [weak self, weak candidate] in
            guard let self, let candidate, self.pending === candidate, self.loadGeneration == token else { return }
            self.timeout?.cancel()
            self.timeout = nil
            let oldLightID = self.assignment?.proxy
            let oldDarkID = self.assignment?.darkProxy
            let outgoing = self.player
            self.player = nil
            self.pending = nil
            self.loading = false
            candidate.onReady = nil
            self.adopt(
                Content(
                    player: candidate,
                    info: movie.info,
                    sourceInfo: originalInfo,
                    url: movie.url,
                    missingReason: missingReason,
                    usingOfflineProxyFallback: offlineFallback
                ),
                assignment: next
            )
            if shouldFade, let outgoing {
                outgoing.onReason = nil
                outgoing.onFailure = nil
                outgoing.onWindowVisibilityChanged = nil
                self.retiring.append(outgoing)
                candidate.fadeIn(duration: 0.38) { [weak self, weak outgoing] in
                    outgoing?.stop()
                    self?.retiring.removeAll { $0 === outgoing }
                }
            } else {
                outgoing?.stop()
                candidate.fadeIn(duration: 0)
            }
            // Persist the new assignment BEFORE releasing in-flight leases so active proxies stay referenced throughout.
            self.onChange?(next)
            self.onPlaybackInstalled?()
            if recordCatalog {
                self.onUserSelectedSource?(next.source, next.bookmark)
            }
            self.releaseAllProxyLeases()
            let newRegisteredID = usedDarkVariant ? next.darkProxy : next.proxy
            if let cacheKey, let newRegisteredID {
                self.onProxyUpdated?(cacheKey, newRegisteredID, nil)
            }
            if oldLightID != next.proxy {
                if let onProxyUpdated = self.onProxyUpdated {
                    onProxyUpdated(nil, next.proxy, oldLightID)
                } else {
                    self.files.removeCopy(oldLightID)
                }
            }
            if oldDarkID != next.darkProxy {
                if let onProxyUpdated = self.onProxyUpdated {
                    onProxyUpdated(nil, next.darkProxy, oldDarkID)
                } else {
                    self.files.removeCopy(oldDarkID)
                }
            }
        }
        candidate.onFailure = { [weak self, weak candidate] in
            guard let self, let candidate, self.loadGeneration == token else { return }
            if self.pending === candidate { self.cancel() }
            self.error = MovieError.playback.localizedDescription
        }
        timeout = Task { [weak self, weak candidate] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, let candidate, self.pending === candidate, self.loadGeneration == token else { return }
            self.cancel()
            self.error = localized("Loading timed out. Check the video file.")
        }
    }
}
