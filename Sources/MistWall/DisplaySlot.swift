import AppKit
import Observation
import WallpaperCore

@Observable @MainActor final class DisplaySlot: Identifiable {
    nonisolated let id: String
    var monitor: Monitor {
        didSet {
            player?.update(frame: monitor.frame)
            pending?.update(frame: monitor.frame)
        }
    }
    private(set) var assignment: Assignment?
    private(set) var info: MovieInfo?
    private(set) var currentURL: URL?
    private(set) var reason: PauseReason?
    private(set) var loading = false
    private(set) var progress: Double?
    var error: String?
    var onChange: ((Assignment?) -> Void)?
    @ObservationIgnored private let files: SettingsFiles
    @ObservationIgnored private(set) var player: DesktopPlayer?
    @ObservationIgnored private var pending: DesktopPlayer?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var policy = PlaybackPolicy()
    @ObservationIgnored private var occluded = false

    init(monitor: Monitor, files: SettingsFiles) {
        self.id = monitor.id
        self.monitor = monitor
        self.files = files
    }

    var status: String {
        if loading { return "正在载入" }
        if info == nil { return assignment == nil ? "系统壁纸" : "无法播放" }
        return reason?.rawValue ?? "播放中"
    }

    func apply(_ policy: PlaybackPolicy) {
        self.policy = policy
        player?.configure(policy, paused: assignment?.paused ?? false)
        // Avoid starting a new player during an intervening global pause.
        pending?.configure(policy, paused: assignment?.paused ?? false)
    }

    func setOccluded(_ occluded: Bool) {
        guard self.occluded != occluded else { return }
        self.occluded = occluded
        player?.setOccluded(occluded)
        pending?.setOccluded(occluded)
    }

    var canTransfer: Bool { !loading && progress == nil && (assignment == nil || player != nil) }

    private struct Content {
        let player: DesktopPlayer?
        let info: MovieInfo?
        let url: URL?
    }

    private var content: Content { Content(player: player, info: info, url: currentURL) }

    /// Reposition both existing windows in a single main-thread turn. No seeks, reloads or cache eviction.
    func exchange(with other: DisplaySlot, local: Assignment?, remote: Assignment?) {
        let left = content
        let right = other.content
        left.player?.onReason = nil
        right.player?.onReason = nil
        adopt(right, assignment: local)
        other.adopt(left, assignment: remote)
    }

    private func adopt(_ content: Content, assignment: Assignment?) {
        player = content.player
        info = content.info
        currentURL = content.url
        self.assignment = assignment
        reason = nil
        error = nil
        guard let player, let assignment else { return }
        player.update(frame: monitor.frame)
        player.setSizing(assignment.sizing)
        player.setOccluded(occluded)
        player.onReason = { [weak self] in self?.reason = $0 }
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
        load(saved)
    }

    func select(_ source: Source) {
        load(Assignment(source: source, sizing: assignment?.sizing ?? .fill))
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
        next.useProxy = enabled
        load(next, generate: enabled && next.proxy == nil)
    }

    func clear() {
        let old = assignment?.proxy
        stopPlayback()
        assignment = nil
        error = nil
        onChange?(nil)
        files.removeCopy(old)
    }

    func cancel() {
        work?.cancel()
        work = nil
        timeout?.cancel()
        timeout = nil
        pending?.stop()
        pending = nil
        loading = false
        progress = nil
        if let unsavedCopy { files.removeCopy(unsavedCopy) }
        unsavedCopy = nil
    }

    func disconnect() {
        onChange = nil
        stopPlayback()
    }

    private func stopPlayback() {
        cancel()
        player?.stop()
        player = nil
        info = nil
        currentURL = nil
        reason = nil
    }

    @ObservationIgnored private var unsavedCopy: UUID?

    private func load(_ requested: Assignment, generate: Bool = false) {
        cancel()
        error = nil
        loading = !generate
        progress = generate ? 0 : nil
        work = Task { [weak self] in
            guard let self else { return }
            var next = requested
            var newID: UUID?
            do {
                var url = files.resolve(&next)
                if generate {
                    let source = try await Movie(url: next.source.url)
                    let id = UUID()
                    newID = id
                    try FileManager.default.createDirectory(at: files.copies, withIntermediateDirectories: true)
                    url = files.copyURL(id)
                    try await source.exportEconomy(to: url) { [weak self] value in
                        if !Task.isCancelled { self?.progress = value }
                    }
                    try Task.checkCancellation()
                    next.proxy = id
                    next.useProxy = true
                }
                let movie = try await Movie(url: url)
                try Task.checkCancellation()
                unsavedCopy = newID
                progress = nil
                loading = true
                install(movie, next)
            } catch {
                files.removeCopy(newID)
                guard !Task.isCancelled else { return }
                cancel()
                self.error = error.localizedDescription
            }
        }
    }

    // Keep the old layer visible until the replacement has decoded its first frame.
    private func install(_ movie: Movie, _ next: Assignment) {
        let candidate = DesktopPlayer(movie: movie, frame: monitor.frame, sizing: next.sizing)
        pending = candidate
        candidate.setOccluded(occluded)
        candidate.configure(policy, paused: next.paused)
        candidate.onReady = { [weak self, weak candidate] in
            guard let self, let candidate, self.pending === candidate else { return }
            self.timeout?.cancel()
            self.timeout = nil
            let oldID = self.assignment?.proxy
            self.player?.stop()
            self.pending = nil
            self.unsavedCopy = nil
            self.loading = false
            candidate.onReady = nil
            self.adopt(Content(player: candidate, info: movie.info, url: movie.url), assignment: next)
            self.onChange?(next)
            if oldID != next.proxy { self.files.removeCopy(oldID) }
        }
        candidate.onFailure = { [weak self, weak candidate] in
            guard let self, let candidate else { return }
            if self.pending === candidate { self.cancel() }
            self.error = MovieError.playback.localizedDescription
        }
        timeout = Task { [weak self, weak candidate] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, let candidate, self.pending === candidate else { return }
            self.cancel()
            self.error = "载入超时，请检查视频文件。"
        }
    }
}
