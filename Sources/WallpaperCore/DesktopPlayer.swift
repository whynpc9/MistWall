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
    private var savedTime: CMTime = .zero
    private var savedLoops = 0
    private var hibernated = false

    private var loaded = false
    private var stopped = false
    private var policy = PlaybackPolicy()
    private var paused = false
    private var occludedByWindows = false
    private let log = Logger(subsystem: "local.MistWall", category: "Playback")

    /// Delay before tearing down a paused player's decoder and IOSurface pool while retaining a static freeze frame.
    public var hibernationDelay: Duration = .seconds(6)

    public var onReady: (() -> Void)?
    public var onFailure: (() -> Void)?
    public var onReason: ((PauseReason?) -> Void)?

    public var reason: PauseReason? { policy.reason(paused: paused, visible: visible) }
    public var visible: Bool { window.occlusionState.contains(.visible) && !occludedByWindows }
    public var ready: Bool { loaded && (hibernated || layer?.isReadyForDisplay == true) }
    public var playing: Bool { queue?.timeControlStatus == .playing }
    public var isHibernated: Bool { hibernated }
    public var loops: Int { savedLoops + (looper?.loopCount ?? 0) }
    public var position: Double {
        if let queue {
            let seconds = queue.currentTime().seconds
            if seconds.isFinite { return seconds }
        }
        return savedTime.seconds.isFinite ? savedTime.seconds : 0
    }
    public var frame: CGRect { window.frame }

    public init(movie: Movie, frame: CGRect, sizing: Sizing) {
        self.movie = movie
        self.sizing = sizing
        window = DesktopWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isOpaque = true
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
        window.orderFrontRegardless()
        log.info("First frame ready")
        onReady?()
        apply()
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
            scheduleHibernation(for: pauseReason)
        } else {
            hibernateTask?.cancel()
            hibernateTask = nil
            if hibernated {
                wake()
            } else if let queue, queue.rate == 0 {
                queue.play()
                log.info("Play")
            }
        }
        onReason?(pauseReason)
    }

    private func scheduleHibernation(for pauseReason: PauseReason) {
        guard !hibernated, hibernateTask == nil else { return }
        let delay: Duration = (pauseReason == .sleep || pauseReason == .locked) ? .milliseconds(500) : hibernationDelay
        hibernateTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            await self?.hibernate()
        }
    }

    private func hibernate() async {
        guard !stopped, !hibernated, loaded, reason != nil else {
            hibernateTask = nil
            return
        }
        if let queue {
            let current = queue.currentTime()
            if current.isValid && current.seconds.isFinite && current.seconds >= 0 {
                savedTime = current
            }
        }
        // Generate a single downscaled freeze frame before tearing down the decoder pipeline so
        // there is never a black flash when the window is revealed or manually paused.
        let targetTime = savedTime
        let maxSize = CGSize(
            width: min(1920, max(640, window.frame.width * window.backingScaleFactor)),
            height: min(1080, max(360, window.frame.height * window.backingScaleFactor))
        )
        let freezeFrame = await Self.captureFreezeFrame(url: movie.url, at: targetTime, maximumSize: maxSize)
        guard !stopped, !hibernated, loaded, reason != nil, !Task.isCancelled else {
            hibernateTask = nil
            return
        }
        if let looper { savedLoops += looper.loopCount }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let freezeFrame { backdropLayer.contents = freezeFrame }
        teardownActivePipeline()
        CATransaction.commit()
        hibernated = true
        hibernateTask = nil
        log.info("Hibernated paused pipeline")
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
        window.delegate = nil
        window.orderOut(nil)
        window.close()
        onReady = nil
        onReason = nil
        onFailure = nil
    }
}
