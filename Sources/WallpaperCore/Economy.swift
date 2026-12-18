@preconcurrency import AVFoundation
import VideoToolbox

struct RenderPlan {
    let size: CGSize
    let frameDuration: CMTime
    let targetFPS: Double
    let targetBitRate: Int
    let transform: CGAffineTransform

    init(bounds: CGRect, transform: CGAffineTransform, fps: Float) {
        let scale = min(1, 1920 / max(bounds.width, bounds.height), 1080 / min(bounds.width, bounds.height))
        func even(_ n: CGFloat) -> CGFloat { max(2, floor(n * scale / 2) * 2) }
        size = CGSize(width: even(bounds.width), height: even(bounds.height))
        self.transform = transform
            .concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .concatenating(CGAffineTransform(scaleX: size.width / bounds.width, y: size.height / bounds.height))
        // Prefer integer decimation for common inputs to avoid a 3:2 cadence on 60 Hz footage.
        let target: Float
        switch fps {
        case 29.9...30.1: target = fps / 2
        case 59.8...60.1: target = fps / 3
        case 49.9...50.1: target = fps / 3
        case 0.1...24: target = fps
        default: target = 24
        }
        targetFPS = Double(target)
        frameDuration = CMTime(seconds: 1 / targetFPS, preferredTimescale: 60000)
        // Target ~3.5 Mbps for 1080p20 HEVC, scaling with pixel rate while staying well below source bitrates.
        let ratio = (Double(size.width * size.height) * targetFPS) / (1920.0 * 1080.0 * 20.0)
        targetBitRate = min(4_500_000, max(400_000, Int(round(3_500_000 * ratio))))
    }
}

private final class ExportBridge: @unchecked Sendable {
    let reader: AVAssetReader
    let output: AVAssetReaderVideoCompositionOutput
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let durationSeconds: Double
    private let lock = NSLock()
    private var cancelled = false
    private var finished = false
    private var lastReport: UInt64 = DispatchTime.now().uptimeNanoseconds
    private var continuation: CheckedContinuation<Void, Error>?

    init(reader: AVAssetReader, output: AVAssetReaderVideoCompositionOutput,
         writer: AVAssetWriter, input: AVAssetWriterInput, durationSeconds: Double) {
        self.reader = reader
        self.output = output
        self.writer = writer
        self.input = input
        self.durationSeconds = max(0.001, durationSeconds)
    }

    var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func shouldReportProgress() -> Bool {
        lock.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now - lastReport >= 250_000_000 else { return false }
            lastReport = now
            return true
        }
    }

    func finish(_ result: Result<Void, Error>) {
        let cont: CheckedContinuation<Void, Error>? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            let c = continuation
            continuation = nil
            return c
        }
        cont?.resume(with: result)
    }

    func cancel() {
        lock.withLock { cancelled = true }
        reader.cancelReading()
        writer.cancelWriting()
        finish(.failure(CancellationError()))
    }
}

extension Movie {
    /// Exports a low-DPB, no-B-frame HEVC economy copy using hardware encoding.
    /// No processing runs in the steady-state playback loop.
    public func exportEconomy(to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let track = try await video.loadTracks(withMediaType: .video).first else {
            throw MovieError.exportUnavailable
        }
        let duration = try await video.load(.duration)
        let plan = RenderPlan(bounds: bounds, transform: transform, fps: info.fps)
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(plan.transform, at: .zero)
        let instruction = AVVideoCompositionInstruction(configuration: .init(
            layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
            timeRange: CMTimeRange(start: .zero, duration: duration)
        ))
        let composition = AVVideoComposition(configuration: .init(
            frameDuration: plan.frameDuration, instructions: [instruction], renderSize: plan.size
        ))

        let reader = try AVAssetReader(asset: video)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        )
        output.videoComposition = composition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MovieError.exportUnavailable }
        reader.add(output)

        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // Disable frame reordering (no B-frames) so the hardware decoder keeps a minimal DPB / IOSurface pool.
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: plan.targetBitRate,
            AVVideoAllowFrameReorderingKey: false,
            AVVideoMaxKeyFrameIntervalKey: max(15, Int(round(plan.targetFPS * 4))),
            AVVideoExpectedSourceFrameRateKey: plan.targetFPS
        ]
        let writerSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: Int(plan.size.width),
            AVVideoHeightKey: Int(plan.size.height),
            AVVideoCompressionPropertiesKey: compression
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: writerSettings)
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = plan.frameDuration.timescale
        guard writer.canAdd(input) else { throw MovieError.exportUnavailable }
        writer.add(input)

        try Task.checkCancellation()
        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? MovieError.exportUnavailable
        }
        writer.startSession(atSourceTime: .zero)

        let bridge = ExportBridge(reader: reader, output: output, writer: writer, input: input,
                                  durationSeconds: duration.seconds)
        let queue = DispatchQueue(label: "local.MistWall.economyExport", qos: .utility)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                bridge.setContinuation(continuation)
                bridge.input.requestMediaDataWhenReady(on: queue) {
                    while bridge.input.isReadyForMoreMediaData {
                        if bridge.isCancelled {
                            bridge.input.markAsFinished()
                            bridge.finish(.failure(CancellationError()))
                            return
                        }
                        if let sample = bridge.output.copyNextSampleBuffer() {
                            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                            if !bridge.input.append(sample) {
                                bridge.reader.cancelReading()
                                bridge.input.markAsFinished()
                                bridge.finish(.failure(bridge.writer.error ?? MovieError.exportUnavailable))
                                return
                            }
                            if pts.isFinite && bridge.shouldReportProgress() {
                                let fraction = min(0.99, max(0, pts / bridge.durationSeconds))
                                Task { @MainActor in progress(fraction) }
                            }
                        } else {
                            bridge.input.markAsFinished()
                            if bridge.isCancelled {
                                bridge.finish(.failure(CancellationError()))
                                return
                            }
                            if bridge.reader.status == .failed {
                                bridge.writer.cancelWriting()
                                bridge.finish(.failure(bridge.reader.error ?? MovieError.exportUnavailable))
                                return
                            }
                            bridge.writer.finishWriting {
                                if bridge.isCancelled {
                                    bridge.finish(.failure(CancellationError()))
                                } else if bridge.writer.status == .completed {
                                    Task { @MainActor in progress(1) }
                                    bridge.finish(.success(()))
                                } else {
                                    bridge.finish(.failure(bridge.writer.error ?? MovieError.exportUnavailable))
                                }
                            }
                            return
                        }
                    }
                }
            }
        } onCancel: {
            bridge.cancel()
        }
        try Task.checkCancellation()
    }
}
