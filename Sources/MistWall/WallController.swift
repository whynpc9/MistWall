import AppKit
import IOKit.ps
import Observation
import OSLog
import WallpaperCore

private func powerSourceCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let controller = Unmanaged<WallController>.fromOpaque(context).takeUnretainedValue()
    Task { @MainActor in controller.powerSourceDidChange() }
}

@MainActor @Observable final class WallController: NSObject {
    static weak var shared: WallController?

    private(set) var slots: [DisplaySlot] = []
    private(set) var settings = Settings()
    private(set) var copiesBytes: Int64 = 0
    private(set) var isDarkAppearance = false
    /// Runtime override set by macOS Focus Filters (`SetFocusFilterIntent`), separate from persisted `settings.allPaused`.
    private(set) var focusPaused = false
    var diagnosticsVisible = false {
        didSet {
            guard diagnosticsVisible != oldValue else { return }
            if diagnosticsVisible {
                identifiers.showDiagnostics(for: slots)
            } else {
                identifiers.hideDiagnostics()
            }
        }
    }
    @ObservationIgnored private let identifiers = ScreenIdentifiers()
    @ObservationIgnored private let exporter = EconomyExportCoordinator()
    @ObservationIgnored private let staticSyncer: StaticWallpaperSyncer
    @ObservationIgnored private var staticSyncTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var staticSyncGenerations: [String: UInt64] = [:]
    var selection: String?
    var fileError: String.LocalizationValue?
    @ObservationIgnored private var policy = PlaybackPolicy()
    @ObservationIgnored private let files: SettingsFiles
    @ObservationIgnored private var reconcile: Task<Void, Never>?
    @ObservationIgnored private var batchEconomy: Task<Void, Never>?
    @ObservationIgnored private var rotationTask: Task<Void, Never>?
    @ObservationIgnored private var rotationDeadlines: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var folderCache: [String: (mtime: Date?, urls: [URL])] = [:]
    @ObservationIgnored private var occlusionLoop: Task<Void, Never>?
    @ObservationIgnored private var occlusionImmediate: Task<Void, Never>?
    @ObservationIgnored private var occlusionGeneration: UInt64 = 0
    @ObservationIgnored private var lastWindowSignature: UInt64 = 0
    @ObservationIgnored private var currentPollSeconds: Double = 1.5
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    private let log = Logger(subsystem: "local.MistWall", category: "Screens")

    var selected: DisplaySlot? { slots.first { $0.id == selection } ?? slots.first }
    var assigned: Bool { slots.contains { $0.assignment != nil } }
    var isEffectivelyAllPaused: Bool { settings.allPaused || focusPaused }

    init(files: SettingsFiles, wallpaperAdapter: any DesktopWallpaperAdapting = SystemDesktopWallpaperAdapter()) {
        self.files = files
        self.staticSyncer = StaticWallpaperSyncer(root: files.root, adapter: wallpaperAdapter)
        super.init()
        exporter.onLeaseReleased = { [weak self] id in
            guard let self else { return }
            let before = self.settings.sharedProxies
            self.files.releaseCopy(id, activeLeases: self.exporter.leasedIDs, keeping: &self.settings)
            if self.settings.sharedProxies != before {
                self.save()
            }
            self.refreshCopiesSize()
        }
        do {
            settings = try files.load()
        } catch {
            fileError = "Couldn’t read settings. Autosave is paused. Check settings.json."
        }
        refreshCopiesSize()
    }

    func start() {
        if fileError == nil {
            files.removeAbandonedCopies(keeping: settings)
            refreshCopiesSize()
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            center.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(workspace(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(windowsChanged), name: name, object: nil)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(lock(_:)), name: .init(name), object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(appearanceNotification),
            name: .init("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in self?.syncSystemAppearance() }
        }
        syncSystemAppearance()
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(powerSourceCallback, pointer)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        }
        powerChanged()
        updateScreens()
    }

    func stop() {
        diagnosticsVisible = false
        identifiers.hideAll()
        reconcile?.cancel()
        batchEconomy?.cancel()
        batchEconomy = nil
        rotationTask?.cancel()
        rotationTask = nil
        rotationDeadlines.removeAll()
        staticSyncTasks.values.forEach { $0.cancel() }
        staticSyncTasks.removeAll()
        staticSyncGenerations.removeAll()
        occlusionLoop?.cancel()
        occlusionLoop = nil
        occlusionImmediate?.cancel()
        occlusionImmediate = nil
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        if let powerSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes)
            self.powerSource = nil
        }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        slots.forEach { $0.disconnect() }
    }

    func refreshCopiesSize() {
        copiesBytes = files.totalCopiesBytes()
    }

    @objc private func screensChanged() {
        reconcile?.cancel()
        reconcile = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.updateScreens()
        }
    }

    private func updateScreens() {
        let knownKeys = Set(settings.assignments.keys).union(slots.map(\.id))
        sync(Monitor.connected(knownKeys: knownKeys))
    }

    func sync(_ connected: [Monitor]) {
        let previous = settings.screenKeys
        let ambiguous = settings.ambiguousHardware
        let monitors = settings.bind(connected)
        if settings.screenKeys != previous || settings.ambiguousHardware != ambiguous { save() }
        identifiers.hideIdentify()
        let existingIDs = Set(slots.map(\.id))
        let sharedActiveSource: Source? = settings.syncMode == .sharedClip
            ? slots.compactMap { $0.assignment?.source }.first
            : nil
        let keys = Set(monitors.map(\.id))
        for slot in slots where !keys.contains(slot.id) {
            cancelStaticSync(for: slot.id)
            slot.disconnect()
        }
        slots = monitors.map { monitor in
            if let current = slots.first(where: { $0.id == monitor.id }) {
                current.monitor = monitor
                current.crossfadeEnabled = settings.crossfade
                current.setDarkAppearance(isDarkAppearance)
                return current
            }
            let slot = DisplaySlot(monitor: monitor, files: files, exporter: exporter)
            slot.crossfadeEnabled = settings.crossfade
            slot.setDarkAppearance(isDarkAppearance)
            wireCallbacks(for: slot, monitorID: monitor.id)
            slot.apply(policy)
            if !existingIDs.isEmpty, let sharedActiveSource {
                var synced = settings.assignments[monitor.id] ?? Assignment(source: sharedActiveSource)
                synced.source = sharedActiveSource
                synced.proxy = files.findSharedProxy(for: sharedActiveSource, preset: synced.preset, in: settings)
                if synced.proxy == nil { synced.useProxy = false }
                settings.assignments[monitor.id] = synced
                save()
                slot.restore(synced)
            } else if let saved = settings.assignments[monitor.id] {
                slot.restore(saved)
            }
            return slot
        }
        selection = selected?.id
        if !settings.syncStaticFrame, settings.staticWallpaperBackups != nil {
            // Restore any display that reconnected after static-frame sync was turned off while unplugged.
            if staticSyncer.restoreAll(connectedMonitors: slots.map(\.monitor), settings: &settings) {
                save()
            }
        } else if settings.syncStaticFrame {
            syncStaticWallpapersForAllSlots()
        }
        if diagnosticsVisible { identifiers.showDiagnostics(for: slots) }
        updateOcclusionMonitor(resetBackoff: true)
        scheduleRotationTimer()
        log.info("Connected screens: \(self.slots.count, privacy: .public)")
    }

    private func wireCallbacks(for slot: DisplaySlot, monitorID: String) {
        slot.lookupSharedProxy = { [weak self] source, preset in
            guard let self else { return nil }
            return self.files.findSharedProxy(for: source, preset: preset, in: self.settings)
        }
        slot.onChange = { [weak self] assignment in
            guard let self else { return }
            let previous = self.settings.assignments[monitorID]
            guard previous != assignment || (assignment == nil && self.settings.rotations?[monitorID] != nil) else { return }
            self.settings.assignments[monitorID] = assignment
            if assignment == nil {
                // Restoring system static wallpaper also turns off automatic rotation on this display.
                self.rotationDeadlines.removeValue(forKey: monitorID)
                if var map = self.settings.rotations {
                    map.removeValue(forKey: monitorID)
                    self.settings.rotations = map.isEmpty ? nil : map
                }
                self.cancelStaticSync(for: monitorID)
                if let targetSlot = self.slots.first(where: { $0.id == monitorID }) {
                    _ = self.staticSyncer.restoreDisplay(targetSlot.monitor, settings: &self.settings)
                }
            }
            self.save()
            if let assignment, self.settings.syncStaticFrame,
               previous?.sizing != assignment.sizing,
               let targetSlot = self.slots.first(where: { $0.id == monitorID }) {
                self.scheduleStaticWallpaperSync(for: targetSlot)
            }
            self.updateOcclusionMonitor(resetBackoff: false)
            if previous?.paused != assignment?.paused || (previous == nil) != (assignment == nil) {
                self.scheduleRotationTimer()
            }
        }
        slot.onPlaybackInstalled = { [weak self, weak slot] in
            guard let self, let slot, self.settings.syncStaticFrame else { return }
            self.scheduleStaticWallpaperSync(for: slot)
        }
        slot.onWindowVisibilityChanged = { [weak self] visible in
            guard let self, self.settings.playInMissionControl, visible else { return }
            self.windowsChanged()
        }
        slot.onUserSelectedSource = { [weak self] source, bookmark in
            guard let self else { return }
            self.settings.recordCatalogUse(of: source, bookmark: bookmark)
            self.save()
        }
        slot.onProxyUpdated = { [weak self] cacheKey, newID, oldID in
            guard let self else { return }
            var changed = false
            if let cacheKey, let newID {
                var map = self.settings.sharedProxies ?? [:]
                if map[cacheKey] != newID {
                    map[cacheKey] = newID
                    self.settings.sharedProxies = map
                    changed = true
                }
            }
            if let oldID, oldID != newID {
                let before = self.settings.sharedProxies
                self.files.releaseCopy(oldID, activeLeases: self.exporter.leasedIDs, keeping: &self.settings)
                if self.settings.sharedProxies != before { changed = true }
            }
            if changed { self.save() }
            self.refreshCopiesSize()
        }
    }

    func identify() { identifiers.show(slots.map(\.monitor)) }

    func number(of slot: DisplaySlot) -> Int {
        (slots.firstIndex { $0 === slot } ?? 0) + 1
    }

    /// Reclaims disk space from economy copies belonging only to disconnected displays (keeping their source assignments intact).
    func removeOfflineScreenCopies() {
        let onlineIDs = Set(slots.map(\.id))
        let onlineProxies = Set(slots.flatMap { $0.assignment?.allProxyIDs ?? [] }).union(exporter.leasedIDs)
        var removedAny = false
        for (screenID, var item) in settings.assignments where !onlineIDs.contains(screenID) {
            let candidates = item.allProxyIDs.filter { !onlineProxies.contains($0) }
            guard !candidates.isEmpty else { continue }
            if let p = item.proxy, !onlineProxies.contains(p) { item.proxy = nil }
            if let dp = item.darkProxy, !onlineProxies.contains(dp) { item.darkProxy = nil }
            if item.proxy == nil && item.darkProxy == nil { item.useProxy = false }
            settings.assignments[screenID] = item
            for id in candidates {
                files.releaseCopy(id, activeLeases: exporter.leasedIDs, keeping: &settings)
            }
            removedAny = true
        }
        if removedAny {
            save()
            refreshCopiesSize()
        }
    }

    var hasRemovableOfflineCopies: Bool {
        let onlineIDs = Set(slots.map(\.id))
        let onlineProxies = Set(slots.flatMap { $0.assignment?.allProxyIDs ?? [] })
        return settings.assignments.contains { key, value in
            !onlineIDs.contains(key) && value.allProxyIDs.contains { !onlineProxies.contains($0) }
        }
    }

    /// A batch switch only reuses existing files. Never start multiple encoders from a menu action.
    func switchable(toEconomy enabled: Bool) -> [DisplaySlot] {
        slots.filter { slot in
            guard let item = slot.assignment, slot.canTransfer else { return false }
            let activeSrc = item.activeSource(darkAppearance: isDarkAppearance)
            let activeProxy = item.usesDarkVariant(darkAppearance: isDarkAppearance) ? item.darkProxy : item.proxy
            let hasProxy = activeProxy != nil || files.findSharedProxy(for: activeSrc, preset: item.preset, in: settings) != nil
            guard hasProxy else { return false }
            return item.useProxy != enabled
        }
    }

    func switchCachedMovies(toEconomy enabled: Bool) {
        batchEconomy?.cancel()
        batchEconomy = nil
        for slot in switchable(toEconomy: enabled) { slot.useEconomy(enabled) }
    }

    /// Displays that benefit from economy copies (either already generated or needing generation).
    func economyCandidates() -> [DisplaySlot] {
        slots.filter { slot in
            guard let item = slot.assignment, slot.canTransfer, !item.useProxy else { return false }
            let info = slot.sourceInfo ?? slot.info
            let activeSrc = item.activeSource(darkAppearance: isDarkAppearance)
            let activeProxy = item.usesDarkVariant(darkAppearance: isDarkAppearance) ? item.darkProxy : item.proxy
            let hasProxy = activeProxy != nil || files.findSharedProxy(for: activeSrc, preset: item.preset, in: settings) != nil
            return hasProxy || info?.needsProxy(for: item.preset) == true
        }
    }

    /// Enables existing/shared proxies immediately, then generates missing proxies serially (deduplicating same-source screens).
    func enableEconomyForAll() {
        batchEconomy?.cancel()
        switchCachedMovies(toEconomy: true)
        let pending = slots.filter { slot in
            guard let item = slot.assignment, slot.canTransfer, !item.useProxy else { return false }
            let activeProxy = item.usesDarkVariant(darkAppearance: isDarkAppearance) ? item.darkProxy : item.proxy
            let info = slot.sourceInfo ?? slot.info
            return activeProxy == nil && info?.needsProxy(for: item.preset) == true
        }
        guard !pending.isEmpty else { return }
        batchEconomy = Task { [weak self] in
            for slot in pending {
                guard let self, !Task.isCancelled else { return }
                guard self.slots.contains(where: { $0 === slot }),
                      let item = slot.assignment, !item.useProxy, slot.canTransfer else { continue }
                slot.useEconomy(true)
                while !Task.isCancelled && (slot.progress != nil || slot.loading) {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                }
            }
        }
    }

    func canSwap(_ a: DisplaySlot, _ b: DisplaySlot) -> Bool {
        a !== b && a.canTransfer && b.canTransfer && (a.assignment != nil || b.assignment != nil) &&
        slots.contains { $0 === a } && slots.contains { $0 === b } && fileError == nil
    }

    @discardableResult
    func swap(_ a: DisplaySlot, _ b: DisplaySlot) -> Bool {
        guard canSwap(a, b) else { return false }
        let left = b.assignment?.placed(on: a.assignment)
        let right = a.assignment?.placed(on: b.assignment)
        var next = settings
        next.assignments[a.id] = left
        next.assignments[b.id] = right
        do {
            try files.save(next)
        } catch {
            a.error = localized("Couldn’t save display settings. Wallpapers were left in place.")
            selection = a.id
            return false
        }
        settings = next
        a.exchange(with: b, local: left, remote: right)
        selection = b.id
        if settings.syncStaticFrame {
            syncOrRestoreSlotStaticWallpaper(a)
            syncOrRestoreSlotStaticWallpaper(b)
        }
        log.info("Transferred wallpapers between two displays")
        return true
    }

    func powerSourceDidChange() {
        powerChanged()
    }

    static func isOnBatteryPower() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }

    @objc private func powerChanged() {
        policy.onBattery = Self.isOnBatteryPower()
        policy.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let thermal = ProcessInfo.processInfo.thermalState
        policy.overheating = thermal == .serious || thermal == .critical
        refresh()
    }

    @objc private func workspace(_ note: Notification) {
        switch note.name {
        case NSWorkspace.sessionDidResignActiveNotification:
            policy.inactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification:
            policy.inactive = false
        case NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification:
            policy.sleeping = true
        case NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification:
            let wasSleeping = policy.sleeping
            policy.sleeping = false
            screensChanged()
            slots.forEach { $0.refreshVolumeAvailability() }
            if wasSleeping {
                rotateWakeTriggeredDisplays()
            }
        case NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification:
            slots.forEach { $0.refreshVolumeAvailability() }
            return
        default:
            return
        }
        powerChanged()
    }

    @objc private func windowsChanged() {
        currentPollSeconds = 1.5
        occlusionImmediate?.cancel()
        occlusionImmediate = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            await self?.evaluateWindowOcclusion()
        }
    }

    @objc private func lock(_ note: Notification) {
        policy.locked = note.name.rawValue == "com.apple.screenIsLocked"
        refresh()
    }

    @objc private func appearanceNotification() {
        syncSystemAppearance()
    }

    func syncSystemAppearance() {
        let dark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        setDarkAppearance(dark)
    }

    func setDarkAppearance(_ isDark: Bool) {
        guard isDarkAppearance != isDark else { return }
        isDarkAppearance = isDark
        slots.forEach { $0.setDarkAppearance(isDark) }
    }

    func setStaticFrameSync(_ enabled: Bool) {
        guard settings.syncStaticFrame != enabled else { return }
        settings.syncStaticFrame = enabled
        if enabled {
            save()
            syncStaticWallpapersForAllSlots()
        } else {
            for id in Array(staticSyncTasks.keys) { cancelStaticSync(for: id) }
            _ = staticSyncer.restoreAll(connectedMonitors: slots.map(\.monitor), settings: &settings)
            save()
        }
    }

    private func cancelStaticSync(for slotID: String) {
        staticSyncGenerations[slotID, default: 0] &+= 1
        staticSyncTasks[slotID]?.cancel()
        staticSyncTasks.removeValue(forKey: slotID)
    }

    private func syncOrRestoreSlotStaticWallpaper(_ slot: DisplaySlot) {
        if slot.assignment != nil {
            scheduleStaticWallpaperSync(for: slot)
        } else {
            cancelStaticSync(for: slot.id)
            if settings.staticWallpaperBackups?[slot.id] != nil,
               staticSyncer.restoreDisplay(slot.monitor, settings: &settings) {
                save()
            }
        }
    }

    private func syncStaticWallpapersForAllSlots() {
        guard settings.syncStaticFrame else { return }
        for slot in slots {
            syncOrRestoreSlotStaticWallpaper(slot)
        }
    }

    private func scheduleStaticWallpaperSync(for slot: DisplaySlot) {
        guard settings.syncStaticFrame,
              fileError == nil,
              let assignment = slot.assignment else { return }
        let videoURL = slot.currentURL ?? (slot.activeSource ?? assignment.source).url
        let sizing = assignment.sizing
        let monitor = slot.monitor
        let slotID = slot.id
        let backupResult = staticSyncer.ensureBackup(for: monitor, settings: &settings)
        guard backupResult.hasBackup else { return }
        if backupResult.newlyCaptured {
            save()
            guard fileError == nil else { return }
        }
        cancelStaticSync(for: slotID)
        let generation = staticSyncGenerations[slotID, default: 0]
        staticSyncTasks[slotID] = Task { [weak self, weak slot] in
            guard let self, !Task.isCancelled, self.settings.syncStaticFrame else { return }
            _ = await self.staticSyncer.applyFrame(
                from: videoURL,
                sizing: sizing,
                for: monitor
            ) { [weak self, weak slot] in
                guard let self, let slot else { return false }
                return self.settings.syncStaticFrame &&
                    self.staticSyncGenerations[slotID, default: 0] == generation &&
                    self.slots.contains(where: { $0 === slot }) &&
                    slot.assignment != nil
            }
        }
    }

    func setFocusFilter(pausePlayback: Bool, preferEconomy: Bool, videoURL: URL? = nil) {
        focusPaused = pausePlayback
        if preferEconomy {
            switchCachedMovies(toEconomy: true)
        }
        if let videoURL, videoURL.isFileURL, FileManager.default.isReadableFile(atPath: videoURL.path) {
            for slot in slots {
                slot.select(.file(videoURL), recordInCatalog: false)
            }
        }
        refresh()
    }

    func setAllPaused(_ paused: Bool) {
        if !paused { focusPaused = false }
        set(\.allPaused, paused)
    }

    func set(_ key: WritableKeyPath<Settings, Bool>, _ value: Bool) {
        if key == \.allPaused && !value {
            focusPaused = false
        }
        settings[keyPath: key] = value
        if key == \.crossfade {
            slots.forEach { $0.crossfadeEnabled = value }
        }
        refresh()
        if key == \.playInMissionControl {
            windowsChanged()
        }
        save()
    }

    // MARK: - Media Catalog, Playlists & Multi-Display Sync

    var favoriteEntries: [CatalogEntry] {
        (settings.catalog ?? []).filter(\.favorite)
    }

    var recentEntries: [CatalogEntry] {
        (settings.catalog ?? []).filter { !$0.favorite }
    }

    func selectSource(_ source: Source, on slot: DisplaySlot) {
        if settings.syncMode == .sharedClip, slots.count > 1 {
            for target in slots {
                target.select(source, recordInCatalog: target === slot)
            }
        } else {
            slot.select(source, recordInCatalog: true)
        }
    }

    func toggleFavorite(for slot: DisplaySlot) {
        guard let item = slot.assignment else { return }
        let useDark = item.usesDarkVariant(darkAppearance: slot.darkAppearance)
        let activeSrc = useDark ? (item.darkSource ?? item.source) : item.source
        let activeBookmark = useDark ? item.darkBookmark : item.bookmark
        _ = settings.toggleFavorite(for: activeSrc, bookmark: activeBookmark)
        save()
        scheduleRotationTimer()
    }

    func removeCatalogEntry(_ entry: CatalogEntry) {
        settings.removeCatalogEntry(id: entry.id)
        save()
        scheduleRotationTimer()
    }

    func applyCatalogEntry(_ entry: CatalogEntry, to slot: DisplaySlot) {
        var resolvedSource = entry.source
        if case .file(let url) = entry.source,
           (!FileManager.default.isReadableFile(atPath: url.path) || Source.isInTrash(url)),
           let bookmark = entry.bookmark {
            var stale = false
            if let healed = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), healed.isFileURL,
               FileManager.default.isReadableFile(atPath: healed.path),
               !Source.isInTrash(healed) {
                resolvedSource = .file(healed)
                rekeyCatalogEntry(oldID: entry.id, healedURL: healed, fallbackBookmark: bookmark)
            }
        }
        selectSource(resolvedSource, on: slot)
    }

    private func rekeyCatalogEntry(oldID: String, healedURL: URL, fallbackBookmark: Data) {
        guard var list = settings.catalog,
              let idx = list.firstIndex(where: { $0.id == oldID }) else { return }
        let newSource = Source.file(healedURL)
        let newID = CatalogEntry.canonicalID(for: newSource)
        let wasFav = list[idx].favorite
        let lastUsed = list[idx].lastUsed
        let freshBookmark = Source.makeBookmark(for: healedURL) ?? fallbackBookmark
        if let dup = list.firstIndex(where: { $0.id == newID && $0.id != oldID }) {
            list[dup].favorite = list[dup].favorite || wasFav
            list[dup].lastUsed = max(list[dup].lastUsed, lastUsed)
            list[dup].bookmark = freshBookmark
            list.remove(at: idx)
        } else {
            list[idx].id = newID
            list[idx].source = newSource
            list[idx].bookmark = freshBookmark
        }
        settings.catalog = list
        save()
    }

    func setSyncMode(_ mode: MultiScreenSyncMode) {
        guard settings.syncMode != mode else { return }
        settings.syncMode = mode
        if mode == .sharedClip, slots.count > 1,
           let primarySource = (selected ?? slots.first)?.assignment?.source {
            for target in slots where target.assignment?.source != primarySource {
                target.select(primarySource, recordInCatalog: false)
            }
        }
        save()
        scheduleRotationTimer()
    }

    func rotationRule(for slot: DisplaySlot) -> RotationRule {
        settings.rotations?[slot.id] ?? RotationRule()
    }

    func setRotationRule(_ rule: RotationRule, for slot: DisplaySlot) {
        var map = settings.rotations ?? [:]
        if rule.mode == .off {
            map.removeValue(forKey: slot.id)
            rotationDeadlines.removeValue(forKey: slot.id)
        } else {
            var normalized = rule
            if normalized.mode == .folder, let url = normalized.folderURL, normalized.folderBookmark == nil {
                normalized.folderBookmark = Source.makeBookmark(for: url)
            }
            map[slot.id] = normalized
            if normalized.intervalMinutes > 0 {
                rotationDeadlines[slot.id] = .now.advanced(by: .seconds(normalized.intervalMinutes * 60))
            } else {
                rotationDeadlines.removeValue(forKey: slot.id)
            }
        }
        settings.rotations = map.isEmpty ? nil : map
        save()
        scheduleRotationTimer()
    }

    func playlistPool(for slot: DisplaySlot, allowFallbackToFavorites: Bool = false) -> [Source] {
        var rule = rotationRule(for: slot)
        switch rule.mode {
        case .off:
            guard allowFallbackToFavorites else { return [] }
            return readableFavorites()
        case .favorites:
            return readableFavorites()
        case .folder:
            guard let folder = WallpaperFolderScanner.resolveFolder(&rule) else { return [] }
            if settings.rotations?[slot.id] != rule {
                settings.rotations?[slot.id] = rule
                save()
            }
            return cachedFolderVideos(in: folder).map(Source.file)
        }
    }

    private func cachedFolderVideos(in folder: URL) -> [URL] {
        let key = folder.standardizedFileURL.path
        let mtime = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
        if let hit = folderCache[key], hit.mtime == mtime {
            return hit.urls
        }
        let scanned = WallpaperFolderScanner.videos(in: folder)
        folderCache[key] = (mtime, scanned)
        return scanned
    }

    private func readableFavorites() -> [Source] {
        let updatedCatalog = settings.catalog ?? []
        var heals: [(oldID: String, url: URL, bookmark: Data)] = []
        var results: [Source] = []
        for idx in updatedCatalog.indices where updatedCatalog[idx].favorite {
            let entry = updatedCatalog[idx]
            switch entry.source {
            case .sample:
                if FileManager.default.isReadableFile(atPath: entry.source.url.path) {
                    results.append(.sample)
                }
            case .file(let url):
                if FileManager.default.isReadableFile(atPath: url.path) && !Source.isInTrash(url) {
                    results.append(.file(url))
                } else if let bookmark = entry.bookmark {
                    var stale = false
                    if let healed = try? URL(
                        resolvingBookmarkData: bookmark,
                        options: [.withoutUI, .withoutMounting],
                        relativeTo: nil,
                        bookmarkDataIsStale: &stale
                    ), healed.isFileURL,
                       FileManager.default.isReadableFile(atPath: healed.path),
                       !Source.isInTrash(healed) {
                        heals.append((entry.id, healed, bookmark))
                        results.append(.file(healed))
                    }
                }
            }
        }
        for heal in heals {
            rekeyCatalogEntry(oldID: heal.oldID, healedURL: heal.url, fallbackBookmark: heal.bookmark)
        }
        return results
    }

    func canAdvanceNext(for slot: DisplaySlot? = nil) -> Bool {
        if let slot, settings.syncMode == .independent {
            return playlistPool(for: slot, allowFallbackToFavorites: true).count >= 2
        }
        return slots.contains { playlistPool(for: $0, allowFallbackToFavorites: true).count >= 2 }
    }

    @discardableResult
    func advanceWallpaper(for targetSlot: DisplaySlot? = nil, automatic: Bool = false) -> Bool {
        guard !slots.isEmpty else { return false }
        if automatic && slots.contains(where: { $0.loading || $0.progress != nil }) {
            // Do not cancel an in-flight economy transcode or load during background timer ticks.
            for slot in slots where rotationRule(for: slot).isActive && rotationRule(for: slot).intervalMinutes > 0 {
                rotationDeadlines[slot.id] = .now.advanced(by: .seconds(60))
            }
            return false
        }

        switch settings.syncMode {
        case .sharedClip:
            let driver = targetSlot
                ?? slots.first(where: { rotationRule(for: $0).isActive && $0.assignment != nil })
                ?? selected
                ?? slots[0]
            if automatic && (driver.assignment == nil || driver.assignment?.paused == true) { return false }
            let pool = playlistPool(for: driver, allowFallbackToFavorites: !automatic)
            let rule = rotationRule(for: driver)
            guard let next = Self.pickNext(from: pool, current: driver.assignment?.source, shuffle: rule.shuffle) else {
                return false
            }
            for slot in slots where !automatic || slot.assignment != nil {
                slot.select(next, recordInCatalog: false, preserveCompanionVariant: true)
                resetDeadline(for: slot)
            }
            return true

        case .linkedAdvance:
            var changed = false
            for slot in slots {
                let rule = rotationRule(for: slot)
                if slot.assignment == nil { continue }
                if automatic && (!rule.isActive || slot.assignment?.paused == true) { continue }
                if !automatic && slot !== targetSlot && !rule.isActive { continue }
                let pool = playlistPool(for: slot, allowFallbackToFavorites: !automatic && slot === targetSlot)
                if let next = Self.pickNext(from: pool, current: slot.activeSource, shuffle: rule.shuffle) {
                    slot.select(next, recordInCatalog: false, preserveCompanionVariant: true)
                    resetDeadline(for: slot)
                    changed = true
                }
            }
            return changed

        case .independent:
            let targets = targetSlot.map { [$0] } ?? slots
            var changed = false
            for slot in targets {
                let rule = rotationRule(for: slot)
                if automatic && (slot.assignment == nil || !rule.isActive || slot.assignment?.paused == true) { continue }
                let pool = playlistPool(for: slot, allowFallbackToFavorites: !automatic)
                if let next = Self.pickNext(from: pool, current: slot.activeSource, shuffle: rule.shuffle) {
                    slot.select(next, recordInCatalog: false, preserveCompanionVariant: true)
                    resetDeadline(for: slot)
                    changed = true
                }
            }
            return changed
        }
    }

    private static func pickNext(from pool: [Source], current: Source?, shuffle: Bool) -> Source? {
        guard !pool.isEmpty else { return nil }
        guard pool.count > 1 else {
            return current == pool[0] ? nil : pool[0]
        }
        let currentPath = current?.url.standardizedFileURL.path
        if shuffle {
            let candidates = pool.filter { $0.url.standardizedFileURL.path != currentPath }
            return (candidates.isEmpty ? pool : candidates).randomElement()
        }
        if let currentPath,
           let idx = pool.firstIndex(where: { $0.url.standardizedFileURL.path == currentPath }) {
            return pool[(idx + 1) % pool.count]
        }
        return pool[0]
    }

    private func resetDeadline(for slot: DisplaySlot) {
        let rule = rotationRule(for: slot)
        if rule.isActive && rule.intervalMinutes > 0 {
            rotationDeadlines[slot.id] = .now.advanced(by: .seconds(rule.intervalMinutes * 60))
        } else {
            rotationDeadlines.removeValue(forKey: slot.id)
        }
    }

    private var shouldRunRotationTimer: Bool {
        guard !settings.allPaused, !focusPaused,
              !policy.sleeping, !policy.locked, !policy.inactive, !policy.overheating,
              !(policy.onBattery && settings.pauseOnBattery),
              !(policy.lowPower && settings.pauseOnLowPower) else { return false }
        return slots.contains { isEligibleForTimedRotation($0) }
    }

    private func isEligibleForTimedRotation(_ slot: DisplaySlot) -> Bool {
        guard let item = slot.assignment, !item.paused else { return false }
        let rule = rotationRule(for: slot)
        return rule.isActive && rule.intervalMinutes > 0
    }

    private func rotateWakeTriggeredDisplays() {
        guard !isEffectivelyAllPaused else { return }
        for slot in slots where slot.assignment != nil && slot.assignment?.paused != true {
            let rule = rotationRule(for: slot)
            if rule.isActive && rule.intervalMinutes == 0 {
                _ = advanceWallpaper(for: slot, automatic: true)
                if settings.syncMode != .independent { break }
            }
        }
    }

    private func scheduleRotationTimer() {
        rotationTask?.cancel()
        rotationTask = nil
        guard shouldRunRotationTimer else { return }

        for slot in slots {
            if isEligibleForTimedRotation(slot) {
                if rotationDeadlines[slot.id] == nil {
                    let mins = rotationRule(for: slot).intervalMinutes
                    rotationDeadlines[slot.id] = .now.advanced(by: .seconds(mins * 60))
                }
            } else {
                rotationDeadlines.removeValue(forKey: slot.id)
            }
        }

        rotationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.shouldRunRotationTimer else { return }
                let activeIDs = Set(self.slots.filter { self.isEligibleForTimedRotation($0) }.map(\.id))
                guard let earliest = activeIDs.compactMap({ id -> (String, ContinuousClock.Instant)? in
                    guard let deadline = self.rotationDeadlines[id] else { return nil }
                    return (id, deadline)
                }).min(by: { $0.1 < $1.1 }) else { return }

                let now = ContinuousClock.Instant.now
                if earliest.1 > now {
                    do { try await Task.sleep(for: now.duration(to: earliest.1)) } catch { return }
                }
                guard !Task.isCancelled, self.shouldRunRotationTimer else { return }
                let dueNow = ContinuousClock.Instant.now
                let dueSlots = self.slots.filter { slot in
                    guard self.isEligibleForTimedRotation(slot),
                          let deadline = self.rotationDeadlines[slot.id] else { return false }
                    return deadline <= dueNow
                }
                for slot in dueSlots {
                    self.resetDeadline(for: slot)
                    _ = self.advanceWallpaper(for: slot, automatic: true)
                    if self.settings.syncMode != .independent { break }
                }
            }
        }
    }

    private func refresh() {
        policy.allPaused = settings.allPaused || focusPaused
        policy.pauseOnBattery = settings.pauseOnBattery
        policy.pauseOnLowPower = settings.pauseOnLowPower
        policy.pauseWhenCovered = settings.pauseWhenCovered
        slots.forEach { $0.apply(policy) }
        updateOcclusionMonitor(resetBackoff: true)
        scheduleRotationTimer()
    }

    private var shouldMonitorOcclusion: Bool {
        guard settings.pauseWhenCovered, !settings.allPaused, !focusPaused,
              !policy.sleeping, !policy.locked, !policy.inactive, !policy.overheating,
              !(policy.onBattery && settings.pauseOnBattery),
              !(policy.lowPower && settings.pauseOnLowPower) else { return false }
        return slots.contains { $0.assignment != nil && $0.assignment?.paused != true }
    }

    private func updateOcclusionMonitor(resetBackoff: Bool) {
        if resetBackoff { currentPollSeconds = 1.5 }
        guard shouldMonitorOcclusion else {
            occlusionGeneration &+= 1
            occlusionLoop?.cancel()
            occlusionLoop = nil
            occlusionImmediate?.cancel()
            occlusionImmediate = nil
            if !settings.pauseWhenCovered {
                slots.forEach { $0.setOccluded(false) }
            }
            return
        }
        if occlusionLoop == nil {
            occlusionLoop = Task { [weak self] in
                await self?.evaluateWindowOcclusion()
                while !Task.isCancelled {
                    let wait = self?.currentPollSeconds ?? 2.0
                    do { try await Task.sleep(for: .milliseconds(Int((wait * 1000).rounded()))) } catch { return }
                    guard let self, !Task.isCancelled, self.shouldMonitorOcclusion else { return }
                    await self.evaluateWindowOcclusion()
                }
            }
        }
    }

    private func evaluateWindowOcclusion() async {
        guard shouldMonitorOcclusion, !slots.isEmpty else { return }
        occlusionGeneration &+= 1
        let generation = occlusionGeneration
        let primaryHeight = slots.first(where: { $0.monitor.isMain })?.monitor.frame.height
            ?? NSScreen.screens.first?.frame.height
            ?? 0
        guard primaryHeight > 0 else { return }

        let displays = slots.map { slot in
            let wsHidden = slot.player.map { !$0.windowIsVisible } ?? false
            return WindowOcclusion.DisplayArea(
                id: slot.id,
                frame: slot.monitor.frame,
                visibleFrame: slot.monitor.visibleFrame,
                alreadyHiddenByWindowServer: wsHidden
            )
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let dockPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        let allowMissionControl = settings.playInMissionControl
        let previouslyOccluded = Set(slots.filter(\.isOccluded).map(\.id))

        // Fast path: every display is already marked hidden by WindowServer (e.g. native full-screen Spaces).
        if displays.allSatisfy(\.alreadyHiddenByWindowServer) {
            for slot in slots { slot.setOccluded(true) }
            currentPollSeconds = 6.0
            return
        }

        let snapshot = await Task.detached(priority: .utility) {
            let windows = WindowOcclusion.currentOnScreenWindows()
            let signature = WindowOcclusion.geometrySignature(windows: windows, ignoringPID: ownPID)
            let mcDisplays = allowMissionControl
                ? WindowOcclusion.missionControlDisplays(
                    displays: displays,
                    primaryHeight: primaryHeight,
                    windows: windows,
                    dockPID: dockPID
                )
                : []
            let occluded = WindowOcclusion.occludedDisplays(
                displays: displays,
                primaryHeight: primaryHeight,
                windows: windows,
                ignoringPID: ownPID,
                dockPID: dockPID,
                allowMissionControlPlayback: allowMissionControl,
                previouslyOccluded: previouslyOccluded
            )
            let idle = WindowOcclusion.userIdleSeconds()
            return (occluded, signature, idle, !mcDisplays.isEmpty)
        }.value

        // Drop stale out-of-order snapshots if a newer event-driven check or topology sync intervened.
        guard !Task.isCancelled, self.occlusionGeneration == generation, self.shouldMonitorOcclusion else { return }
        var stateChanged = false
        for slot in slots {
            let nextOccluded = snapshot.0.contains(slot.id)
            if slot.player != nil, slot.reason == .covered, !nextOccluded { stateChanged = true }
            if slot.player != nil, slot.reason == nil, nextOccluded { stateChanged = true }
            slot.setOccluded(nextOccluded)
        }

        let anyCovered = !snapshot.0.isEmpty
        if allowMissionControl && snapshot.3 {
            // While Mission Control is active, poll quickly so exiting restores occlusion promptly.
            lastWindowSignature = snapshot.1
            currentPollSeconds = 0.6
        } else if stateChanged || snapshot.1 != lastWindowSignature {
            lastWindowSignature = snapshot.1
            currentPollSeconds = 1.5
        } else if allowMissionControl && anyCovered {
            // Opt-in Mission Control playback: cap covered idle backoff so entering Mission Control responds within ~1.5s.
            currentPollSeconds = 1.5
        } else if snapshot.2 > 15 {
            currentPollSeconds = 6.0
        } else {
            currentPollSeconds = min(6.0, currentPollSeconds * 1.6)
        }
    }

    private func save() {
        guard fileError == nil else { return }
        do { try files.save(settings) }
        catch { fileError = "Couldn’t save settings. Check free space and folder permissions." }
    }
}
