import AppKit
import Observation
import OSLog
import WallpaperCore

@MainActor @Observable final class WallController: NSObject {
    private(set) var slots: [DisplaySlot] = []
    private(set) var settings = Settings()
    @ObservationIgnored private let identifiers = ScreenIdentifiers()
    var selection: String?
    var fileError: String?
    @ObservationIgnored private var policy = PlaybackPolicy()
    @ObservationIgnored private let files: SettingsFiles
    @ObservationIgnored private var reconcile: Task<Void, Never>?
    private let log = Logger(subsystem: "local.MistWall", category: "Screens")

    var selected: DisplaySlot? { slots.first { $0.id == selection } ?? slots.first }
    var assigned: Bool { slots.contains { $0.assignment != nil } }

    init(files: SettingsFiles) {
        self.files = files
        super.init()
        do {
            settings = try files.load()
        } catch {
            fileError = "无法读取配置，已停止自动保存。请检查 settings.json。"
        }
    }

    func start() {
        if fileError == nil { files.removeAbandonedCopies(keeping: settings) }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            center.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(workspace(_:)), name: name, object: nil)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(lock(_:)), name: .init(name), object: nil)
        }
        powerChanged()
        updateScreens()
    }

    func stop() {
        identifiers.hide()
        reconcile?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        slots.forEach { $0.disconnect() }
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
        identifiers.hide()
        let keys = Set(monitors.map(\.id))
        for slot in slots where !keys.contains(slot.id) { slot.disconnect() }
        slots = monitors.map { monitor in
            if let current = slots.first(where: { $0.id == monitor.id }) {
                current.monitor = monitor
                return current
            }
            let slot = DisplaySlot(monitor: monitor, files: files)
            slot.onChange = { [weak self] assignment in
                guard let self, self.settings.assignments[monitor.id] != assignment else { return }
                self.settings.assignments[monitor.id] = assignment
                self.save()
            }
            slot.apply(policy)
            if let saved = settings.assignments[monitor.id] { slot.restore(saved) }
            return slot
        }
        selection = selected?.id
        log.info("Connected screens: \(self.slots.count, privacy: .public)")
    }

    func identify() { identifiers.show(slots.map(\.monitor)) }

    func number(of slot: DisplaySlot) -> Int {
        (slots.firstIndex { $0 === slot } ?? 0) + 1
    }

    /// A batch switch only reuses existing files. Never start multiple encoders from a menu action.
    func switchable(toEconomy enabled: Bool) -> [DisplaySlot] {
        slots.filter { slot in
            guard let item = slot.assignment, slot.canTransfer, item.proxy != nil else { return false }
            return item.useProxy != enabled
        }
    }

    func switchCachedMovies(toEconomy enabled: Bool) {
        for slot in switchable(toEconomy: enabled) { slot.useEconomy(enabled) }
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
            a.error = "无法保存屏幕配置，壁纸没有交换。"
            selection = a.id
            return false
        }
        settings = next
        a.exchange(with: b, local: left, remote: right)
        selection = b.id
        log.info("Transferred wallpapers between two displays")
        return true
    }

    @objc private func powerChanged() {
        policy.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let thermal = ProcessInfo.processInfo.thermalState
        policy.overheating = thermal == .serious || thermal == .critical
        refresh()
    }

    @objc private func workspace(_ note: Notification) {
        switch note.name {
        case NSWorkspace.sessionDidResignActiveNotification: policy.inactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: policy.inactive = false
        case NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification: policy.sleeping = true
        case NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification:
            policy.sleeping = false
            screensChanged()
        default: return
        }
        powerChanged()
    }

    @objc private func lock(_ note: Notification) {
        policy.locked = note.name.rawValue == "com.apple.screenIsLocked"
        refresh()
    }

    func set(_ key: WritableKeyPath<Settings, Bool>, _ value: Bool) {
        settings[keyPath: key] = value
        refresh()
        save()
    }

    private func refresh() {
        policy.allPaused = settings.allPaused
        policy.pauseOnLowPower = settings.pauseOnLowPower
        policy.pauseWhenCovered = settings.pauseWhenCovered
        slots.forEach { $0.apply(policy) }
    }

    private func save() {
        guard fileError == nil else { return }
        do { try files.save(settings) }
        catch { fileError = "无法保存配置。请检查存储空间和目录权限。" }
    }
}
