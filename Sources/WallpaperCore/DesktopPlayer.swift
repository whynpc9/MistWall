import AppKit
import AVFoundation
import OSLog

private final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor public final class DesktopPlayer: NSObject, NSWindowDelegate {
    private let movie: Movie
    private let window: NSWindow
    private let rootLayer = CALayer()
    private let backdropLayer = CALayer()
    private var sizing: Sizing

    private var queue: AVQueuePlayer?
    private var layer: AVPlayerLayer?
    private var looper: AVPlayerLooper?
    private var observations = [NSKeyValueObservation]()

    private var wakingQueue: AVQueuePlayer?
    private var wakingLayer: AVPlayerLayer?
    private var wakingLooper: AVPlayerLooper?
    private var wakingObservations = [NSKeyValueObservation]()

    private var hibernateTask: Task<Void, Never>?
    private var hibernateGeneration: UInt64 = 0
    private var scheduledHibernateReason: PauseReason?
    private var savedTime: CMTime = .zero
    private var savedLoops = 0
    private var hibernated = false
    private var cachedPoster: CGImage?

    private let initStart: ContinuousClock.Instant = .now
    private var wakeStart: ContinuousClock.Instant?

    private var loaded = false
    private var stopped = false
    private var policy = PlaybackPolicy()
    private var paused = false
    private var occludedByWindows = false
    private let log = Logger(subsystem: "local.MistWall", category: "Playback")

    /// Delay before tearing down a paused player's decoder and IOSurface pool.
    public var hibernationDelay: Duration = .seconds(6)

    public var onReady: (() -> Void)?
    public var onFailure: (() -> Void)?
    public var onReason: ((PauseReason?) -> Void)?

    public var reason: PauseReason? { policy.reason(paused: paused, visible: visible) }
    public var windowIsVisible: Bool { window.occlusionState.contains(.visible) }
    public var visible: Bool { windowIsVisible && !occludedByWindows }
    public var ready: Bool { loaded && (hibernated || layer?.isReadyForDisplay == true) }
    public var playing: Bool { queue?.timeControlStatus == .playing }
    public var isHibernated: Bool { hibernated }
    public var hasFreezeBackdrop: Bool { backdropLayer.contents != nil }
    public private(set) var firstFrameLatencyMs: Double?
    public private(set) var lastWakeLatencyMs: Double?
    public var loops: Int { savedLoops + (looper?.loopCount ?? 0) }
    public var position: Double {
        if let queue {
            let seconds = queue.currentTime().seconds
            if seconds.isFinite { return seconds }
        }
        return savedTime.seconds.isFinite ? savedTime.seconds : 0
    }
    public var frame: CGRect { window.frame }

    /// Live rendered frame rate reported by AVFoundation without adding a polling timer.
    public var renderedFPS: Float? {
        guard playing, let item = queue?.currentItem else { return nil }
        for track in item.tracks where track.assetTrack?.mediaType == .video {
            let rate = track.currentVideoFrameRate
            if rate.isFinite && rate > 0 { return rate }
        }
        return nil
    }

    public var playbackErrorCount: Int {
        queue?.currentItem?.errorLog()?.events.count ?? 0
    }

    public init(movie: Movie, frame: CGRect, sizing: Sizing, startsTransparent: Bool = false) {
        self.movie = movie
        self.sizing = sizing
        window = DesktopWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isOpaque = !startsTransparent
        if startsTransparent {
            window.alphaValue = 0
        }
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.animationBehavior = .none
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.setFrame(frame, display: false)

        let bounds = CGRect(origin: .zero, size: frame.size)
        rootLayer.frame = bounds
        rootLayer.backgroundColor = NSColor.black.cgColor
        backdropLayer.frame = bounds
        backdropLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        backdropLayer.masksToBounds = true
        rootLayer.addSublayer(backdropLayer)

        let host = NSView(frame: bounds)
        host.layer = rootLayer
        host.wantsLayer = true
        window.contentView = host

        super.init()
        window.delegate = self
        setSizing(sizing)

        let (initialQueue, initialLooper, initialLayer) = makePipeline(bounds: bounds)
        queue = initialQueue
        looper = initialLooper
        layer = initialLayer
        rootLayer.addSublayer(initialLayer)

        observations = [
            initialLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.showWhenReady() }
            },
            initialLooper.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            },
            initialQueue.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            }
        ]
    }

    private func makePipeline(bounds: CGRect) -> (AVQueuePlayer, AVPlayerLooper, AVPlayerLayer) {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false

        let item = AVPlayerItem(asset: movie.video)
        item.preferredForwardBufferDuration = 1.0
        let loop = AVPlayerLooper(player: player, templateItem: item)

        let videoLayer = AVPlayerLayer(player: player)
        videoLayer.frame = bounds
        videoLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        videoLayer.videoGravity = videoGravity(for: sizing)
        return (player, loop, videoLayer)
    }

    private func videoGravity(for sizing: Sizing) -> AVLayerVideoGravity {
        switch sizing {
        case .fill: .resizeAspectFill
        case .fit: .resizeAspect
        case .stretch: .resize
        }
    }

    private func contentsGravity(for sizing: Sizing) -> CALayerContentsGravity {
        switch sizing {
        case .fill: .resizeAspectFill
        case .fit: .resizeAspect
        case .stretch: .resize
        }
    }

    private func checkForFailure() {
        guard !stopped else { return }
        if looper?.status == .failed || queue?.status == .failed ||
           wakingLooper?.status == .failed || wakingQueue?.status == .failed {
            log.error("Video pipeline failed")
            onFailure?()
        }
    }

    private func showWhenReady() {
        guard !stopped, !loaded, layer?.isReadyForDisplay == true else { return }
        loaded = true
        let elapsed = initStart.duration(to: .now)
        let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) * 1e-15
        firstFrameLatencyMs = ms
        window.orderFrontRegardless()
        log.info("First frame ready in \(ms, format: .fixed(precision: 1)) ms")
        onReady?()
        apply()
    }

    /// Smoothly fades in a newly readied wallpaper window over the outgoing player, then restores full opacity flag.
    public func fadeIn(duration: TimeInterval, completion: (@MainActor @Sendable () -> Void)? = nil) {
        guard duration > 0.01, !stopped else {
            window.alphaValue = 1
            window.isOpaque = true
            completion?()
            return
        }
        window.isOpaque = false
        window.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            Task { @MainActor in
                if let self, !self.stopped {
                    self.window.alphaValue = 1
                    self.window.isOpaque = true
                }
                completion?()
            }
        }
    }

    public func update(frame: CGRect) {
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    public func setSizing(_ sizing: Sizing) {
        self.sizing = sizing
        let video = videoGravity(for: sizing)
        let contents = contentsGravity(for: sizing)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.videoGravity = video
        wakingLayer?.videoGravity = video
        backdropLayer.contentsGravity = contents
        CATransaction.commit()
    }

    public func configure(_ policy: PlaybackPolicy, paused: Bool) {
        self.policy = policy
        self.paused = paused
        apply()
    }

    public func setOccluded(_ occluded: Bool) {
        guard occludedByWindows != occluded else { return }
        occludedByWindows = occluded
        apply()
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) { apply() }

    private func apply() {
        guard loaded, !stopped else { return }
        let pauseReason = reason
        if let pauseReason {
            cancelWake()
            if let queue, queue.rate != 0 {
                queue.pause()
                log.info("Pause: \(pauseReason.rawValue, privacy: .public)")
            }
            // Drop any lingering freeze bitmap immediately on system sleep/lock/session switch.
            if Self.isSystemInvisibleReason(pauseReason) || !windowIsVisible {
                backdropLayer.contents = nil
                cachedPoster = nil
            }
            // If pause reason changed while a hibernation task was already sleeping/decoding, restart it cleanly.
            if scheduledHibernateReason != pauseReason, !hibernated {
                hibernateTask?.cancel()
                hibernateTask = nil
                scheduledHibernateReason = nil
            }
            scheduleHibernation(for: pauseReason)
        } else {
            hibernateGeneration &+= 1
            hibernateTask?.cancel()
            hibernateTask = nil
            scheduledHibernateReason = nil
            if hibernated {
                wake()
            } else if let queue, queue.rate == 0 {
                queue.play()
                log.info("Play")
            }
        }
        onReason?(pauseReason)
    }

    private static func isSystemInvisibleReason(_ reason: PauseReason) -> Bool {
        switch reason {
        case .sleep, .locked, .session: true
        case .user, .covered, .battery, .power, .thermal: false
        }
    }

    private func scheduleHibernation(for pauseReason: PauseReason) {
        guard !hibernated, hibernateTask == nil else { return }
        hibernateGeneration &+= 1
        let token = hibernateGeneration
        scheduledHibernateReason = pauseReason
        let delay: Duration = Self.isSystemInvisibleReason(pauseReason) ? .milliseconds(500) : hibernationDelay
        hibernateTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.hibernate(generation: token, expectedReason: pauseReason)
        }
    }

    private func hibernate(generation: UInt64, expectedReason: PauseReason) async {
        guard !stopped, !hibernated, loaded,
              hibernateGeneration == generation,
              let currentReason = reason,
              currentReason == expectedReason else {
            if hibernateGeneration == generation {
                hibernateTask = nil
                scheduledHibernateReason = nil
            }
            return
        }
        if let queue {
            let current = queue.currentTime()
            if current.isValid && current.seconds.isFinite && current.seconds >= 0 {
                savedTime = current
            }
        }

        var freezeFrame: CGImage?
        if Self.isSystemInvisibleReason(currentReason) || !windowIsVisible {
            // Display is asleep, locked, inactive, or on another full-screen Space:
            // skip disk reads & decoder spin-up completely and retain zero bitmap RAM.
            freezeFrame = nil
            cachedPoster = nil
        } else if currentReason == .covered {
            // Covered by opaque windows: reuse cached poster thumbnail instead of spawning
            // AVAssetImageGenerator on every window maximize/minimize cycle.
            let isPortrait = window.frame.height > window.frame.width
            let posterBounds = isPortrait ? CGSize(width: 540, height: 960) : CGSize(width: 960, height: 540)
            if let cachedPoster {
                freezeFrame = cachedPoster
            } else if FileManager.default.isReadableFile(atPath: movie.url.path) {
                let poster = try? await PosterCache.shared.poster(
                    for: movie.url,
                    maximumSize: posterBounds
                )
                if hibernateGeneration == generation, reason == expectedReason, windowIsVisible {
                    cachedPoster = poster
                    freezeFrame = poster
                }
            }
        } else {
            // Visible pause (.user, .battery, .power, .thermal): capture current timestamp once, respecting orientation.
            let targetTime = savedTime
            let isPortrait = window.frame.height > window.frame.width
            let limitW: CGFloat = isPortrait ? 720 : 1280
            let limitH: CGFloat = isPortrait ? 1280 : 720
            let minW: CGFloat = isPortrait ? 360 : 640
            let minH: CGFloat = isPortrait ? 640 : 360
            let maxSize = CGSize(
                width: min(limitW, max(minW, window.frame.width * window.backingScaleFactor)),
                height: min(limitH, max(minH, window.frame.height * window.backingScaleFactor))
            )
            if FileManager.default.isReadableFile(atPath: movie.url.path),
               let captured = await Self.captureFreezeFrame(url: movie.url, at: targetTime, maximumSize: maxSize) {
                freezeFrame = captured
            } else {
                freezeFrame = cachedPoster
            }
        }

        guard !stopped, !hibernated, loaded, !Task.isCancelled,
              hibernateGeneration == generation,
              let finalReason = reason else {
            if hibernateGeneration == generation {
                hibernateTask = nil
                scheduledHibernateReason = nil
            }
            return
        }
        // Re-validate visibility/system state after suspension so entering sleep/lock mid-decode never commits a bitmap.
        if Self.isSystemInvisibleReason(finalReason) || !windowIsVisible {
            freezeFrame = nil
            cachedPoster = nil
        } else if finalReason != expectedReason {
            // Pause category changed mid-decode (e.g. covered -> user); reschedule for the new reason.
            hibernateTask = nil
            scheduledHibernateReason = nil
            scheduleHibernation(for: finalReason)
            return
        }

        if let looper { savedLoops += looper.loopCount }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.contents = freezeFrame
        teardownActivePipeline()
        CATransaction.commit()
        hibernated = true
        hibernateTask = nil
        scheduledHibernateReason = nil
        log.info("Hibernated paused pipeline (backdrop=\(freezeFrame != nil, privacy: .public))")
    }

    private nonisolated static func captureFreezeFrame(url: URL, at time: CMTime, maximumSize: CGSize) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        return try? await generator.image(at: time).image
    }

    private func wake() {
        guard !stopped, hibernated, wakingLayer == nil else { return }
        wakeStart = .now
        let (newQueue, newLooper, newLayer) = makePipeline(bounds: rootLayer.bounds)
        newLayer.isHidden = true
        rootLayer.addSublayer(newLayer)
        if savedTime.isValid && savedTime > .zero {
            let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
            newQueue.seek(to: savedTime, toleranceBefore: tolerance, toleranceAfter: tolerance)
        }
        wakingQueue = newQueue
        wakingLooper = newLooper
        wakingLayer = newLayer
        wakingObservations = [
            newLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.finishWake() }
            },
            newLooper.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            },
            newQueue.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            }
        ]
        log.info("Waking hibernated pipeline")
    }

    private func finishWake() {
        guard !stopped, let candidate = wakingLayer, candidate.isReadyForDisplay else { return }
        guard let newQueue = wakingQueue, let newLooper = wakingLooper else { return }
        if let wakeStart {
            let elapsed = wakeStart.duration(to: .now)
            lastWakeLatencyMs = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) * 1e-15
        }
        wakeStart = nil
        wakingObservations.removeAll()
        wakingQueue = nil
        wakingLooper = nil
        wakingLayer = nil

        queue = newQueue
        looper = newLooper
        layer = candidate
        hibernated = false
        observations = [
            newLooper.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            },
            newQueue.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            }
        ]

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        candidate.isHidden = false
        backdropLayer.contents = nil
        CATransaction.commit()
        apply()
    }

    private func teardownActivePipeline() {
        observations.removeAll()
        queue?.pause()
        layer?.player = nil
        layer?.removeFromSuperlayer()
        looper?.disableLooping()
        queue?.removeAllItems()
        layer = nil
        looper = nil
        queue = nil
    }

    private func cancelWake() {
        wakeStart = nil
        wakingObservations.removeAll()
        wakingQueue?.pause()
        wakingLayer?.player = nil
        wakingLayer?.removeFromSuperlayer()
        wakingLooper?.disableLooping()
        wakingQueue?.removeAllItems()
        wakingLayer = nil
        wakingLooper = nil
        wakingQueue = nil
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        hibernateTask?.cancel()
        hibernateTask = nil
        cancelWake()
        teardownActivePipeline()
        backdropLayer.contents = nil
        cachedPoster = nil
        window.delegate = nil
        window.orderOut(nil)
        window.close()
        onReady = nil
        onReason = nil
        onFailure = nil
    }
}
