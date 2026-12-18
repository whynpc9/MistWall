import AVFoundation

struct RenderPlan {
    let size: CGSize
    let frameDuration: CMTime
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
        frameDuration = CMTime(seconds: 1 / Double(target), preferredTimescale: 60000)
    }
}

extension Movie {
    /// The caller owns the destination. No processing runs in the steady-state playback loop.
    public func exportEconomy(to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let session = AVAssetExportSession(asset: video, presetName: AVAssetExportPresetHEVCHighestQuality),
              let track = try await video.loadTracks(withMediaType: .video).first else { throw MovieError.exportUnavailable }
        let plan = RenderPlan(bounds: bounds, transform: transform, fps: info.fps)
        var layer = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
        layer.setTransform(plan.transform, at: .zero)
        let instruction = AVVideoCompositionInstruction(configuration: .init(
            layerInstructions: [AVVideoCompositionLayerInstruction(configuration: layer)],
            timeRange: CMTimeRange(start: .zero, duration: try await video.load(.duration))
        ))
        session.videoComposition = AVVideoComposition(configuration: .init(
            frameDuration: plan.frameDuration, instructions: [instruction], renderSize: plan.size
        ))
        let monitor = Task {
            for await state in session.states(updateInterval: 0.4) {
                if case .exporting(let value) = state { progress(value.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        try Task.checkCancellation()
        try await session.export(to: url, as: .mov)
    }
}
