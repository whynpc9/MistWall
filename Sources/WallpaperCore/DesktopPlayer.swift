import AppKit
import AVFoundation
import OSLog

private final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor public final class DesktopPlayer: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let queue = AVQueuePlayer()
    private let layer: AVPlayerLayer
    private let looper: AVPlayerLooper
    private var observations = [NSKeyValueObservation]()
    private var loaded = false
    private var stopped = false
    private var policy = PlaybackPolicy()
    private var paused = false
    private let log = Logger(subsystem: "local.MistWall", category: "Playback")

    public var onReady: (() -> Void)?
    public var onFailure: (() -> Void)?
    public var onReason: ((PauseReason?) -> Void)?

    public var reason: PauseReason? { policy.reason(paused: paused, visible: visible) }
    public var visible: Bool { window.occlusionState.contains(.visible) }
    public var ready: Bool { loaded && layer.isReadyForDisplay }
    public var playing: Bool { queue.timeControlStatus == .playing }
    public var loops: Int { looper.loopCount }
    public var position: Double { queue.currentTime().seconds }
    public var frame: CGRect { window.frame }

    public init(movie: Movie, frame: CGRect, sizing: Sizing) {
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

        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        queue.allowsExternalPlayback = false
        let item = AVPlayerItem(asset: movie.video)
        looper = AVPlayerLooper(player: queue, templateItem: item)
        layer = AVPlayerLayer(player: queue)
        let host = NSView(frame: CGRect(origin: .zero, size: frame.size))
        host.layer = layer
        host.wantsLayer = true
        window.contentView = host
        super.init()
        window.delegate = self
        setSizing(sizing)
        observations = [
            layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.showWhenReady() }
            },
            looper.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            },
            queue.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkForFailure() }
            }
        ]
    }

    private func checkForFailure() {
        guard !stopped, looper.status == .failed || queue.status == .failed else { return }
        log.error("Video pipeline failed")
        onFailure?()
    }

    private func showWhenReady() {
        guard !stopped, !loaded, layer.isReadyForDisplay else { return }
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
        layer.videoGravity = switch sizing {
        case .fill: .resizeAspectFill
        case .fit: .resizeAspect
        case .stretch: .resize
        }
    }

    public func configure(_ policy: PlaybackPolicy, paused: Bool) {
        self.policy = policy
        self.paused = paused
        apply()
    }

    public func windowDidChangeOcclusionState(_ notification: Notification) { apply() }

    private func apply() {
        guard loaded, !stopped else { return }
        let pauseReason = reason
        if let pauseReason {
            if queue.rate != 0 {
                queue.pause()
                log.info("Pause: \(pauseReason.rawValue, privacy: .public)")
            }
        } else if queue.rate == 0 {
            queue.play()
            log.info("Play")
        }
        onReason?(pauseReason)
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        observations.removeAll()
        window.delegate = nil
        queue.pause()
        layer.player = nil
        looper.disableLooping()
        queue.removeAllItems()
        window.orderOut(nil)
        window.close()
        onReady = nil
        onReason = nil
        onFailure = nil
    }
}
