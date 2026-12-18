import AVFoundation
import CoreMedia
import VideoToolbox

public enum MovieError: LocalizedError {
    case missing, invalid, exportUnavailable, playback
    public var errorDescription: String? {
        switch self {
        case .missing: InterfaceLanguage.current.text("The video is missing or unreadable. Choose it again.")
        case .invalid: InterfaceLanguage.current.text("Can’t play this video. Choose a local MP4 or MOV video.")
        case .exportUnavailable: InterfaceLanguage.current.text("Couldn’t create an economy copy of this video.")
        case .playback: InterfaceLanguage.current.text("Playback failed. Try again or choose another video.")
        }
    }
}

public enum EconomyPreset: String, Codable, Sendable, CaseIterable {
    case saver = "极致省电"
    case balanced = "均衡默认"
    case sharp = "大屏清晰"

    public var maxLongEdge: CGFloat {
        switch self {
        case .saver, .balanced: 1920
        case .sharp: 2560
        }
    }

    public var maxShortEdge: CGFloat {
        switch self {
        case .saver, .balanced: 1080
        case .sharp: 1440
        }
    }

    public var maxFPS: Float {
        switch self {
        case .saver: 15
        case .balanced: 24
        case .sharp: 30
        }
    }

    public var cacheTag: String {
        switch self {
        case .saver: "saver"
        case .balanced: "balanced"
        case .sharp: "sharp"
        }
    }

    public var summary: String {
        switch self {
        case .saver: InterfaceLanguage.current.text("Up to 1080p · 15 fps")
        case .balanced: InterfaceLanguage.current.text("Up to 1080p · 20–24 fps")
        case .sharp: InterfaceLanguage.current.text("Up to 1440p · 24–30 fps")
        }
    }
}

public enum PlaybackGrade: String, Equatable, Sendable {
    case direct = "低开销直放"
    case recommendProxy = "建议节能副本"
    case softwareWarning = "软解高耗 · 建议转副本"
}

public struct ProxyEstimate: Equatable, Sendable {
    public let size: CGSize
    public let fps: Double
    public let estimatedBytes: Int64
}

public struct MovieInfo: Equatable, Sendable {
    public let size: CGSize
    public let fps: Float
    public let codec: FourCharCode
    public let duration: Double
    public let hasAudio: Bool
    public let fileSize: Int64
    public let isHDR: Bool

    public init(size: CGSize, fps: Float, codec: FourCharCode, duration: Double,
                hasAudio: Bool, fileSize: Int64 = 0, isHDR: Bool = false) {
        self.size = size
        self.fps = fps
        self.codec = codec
        self.duration = duration
        self.hasAudio = hasAudio
        self.fileSize = fileSize
        self.isHDR = isHDR
    }

    public var codecName: String {
        switch codec {
        case kCMVideoCodecType_H264: "H.264"
        case kCMVideoCodecType_HEVC: "HEVC"
        case kCMVideoCodecType_AV1: "AV1"
        default: String(decoding: (0..<4).reversed().map { UInt8(truncatingIfNeeded: codec >> ($0*8)) }, as: UTF8.self)
        }
    }

    public var supportsHardware: Bool { VTIsHardwareDecodeSupported(codec) }

    public func needsProxy(for preset: EconomyPreset) -> Bool {
        max(size.width, size.height) > preset.maxLongEdge ||
        min(size.width, size.height) > preset.maxShortEdge ||
        fps > preset.maxFPS + 0.1 ||
        !supportsHardware ||
        isHDR
    }

    public var needsProxy: Bool { needsProxy(for: .balanced) }

    public var grade: PlaybackGrade {
        if !supportsHardware { return .softwareWarning }
        if needsProxy { return .recommendProxy }
        return .direct
    }

    public func estimateProxy(for preset: EconomyPreset = .balanced) -> ProxyEstimate {
        let plan = RenderPlan(bounds: CGRect(origin: .zero, size: size), transform: .identity, fps: fps, preset: preset)
        let rawBytes = (Double(plan.targetBitRate) / 8.0) * max(0.1, duration) * 1.04
        return ProxyEstimate(size: plan.size, fps: plan.targetFPS, estimatedBytes: Int64(rawBytes.rounded()))
    }
}

/// All AVFoundation objects are created/controlled on the main actor. Track and frame reads are async.
@MainActor public struct Movie {
    public let url: URL
    public let info: MovieInfo
    let video: AVAsset
    let transform: CGAffineTransform
    let bounds: CGRect

    public init(url: URL) async throws {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else { throw MovieError.missing }
        let fileSize = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable),
              let track = try await asset.loadTracks(withMediaType: .video).first else { throw MovieError.invalid }
        let (size, tx, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let rect = CGRect(origin: .zero, size: size).applying(tx).standardized
        let range = try await track.load(.timeRange)
        guard rect.width >= 2, rect.height >= 2, range.duration.seconds.isFinite, range.duration.seconds > 0,
              let format = try await track.load(.formatDescriptions).first else { throw MovieError.invalid }
        let audio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let hdr = Self.detectHDR(format)
        self.info = MovieInfo(size: rect.size, fps: rate, codec: format.mediaSubType.rawValue,
                              duration: range.duration.seconds, hasAudio: audio, fileSize: fileSize, isHDR: hdr)
        self.url = url
        transform = tx
        bounds = rect
        // A muted player can still decode audio. Keep only the video track, without re-encoding.
        let duration = try await asset.load(.duration)
        if audio || range.start != .zero || duration != range.duration {
            let composition = AVMutableComposition()
            guard let dest = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw MovieError.invalid }
            try dest.insertTimeRange(range, of: track, at: .zero)
            dest.preferredTransform = tx
            video = composition
        } else {
            video = asset
        }
        _ = try await video.load(.duration)
        try Task.checkCancellation()
    }

    private nonisolated static func detectHDR(_ format: CMFormatDescription) -> Bool {
        let subType = CMFormatDescriptionGetMediaSubType(format)
        // Dolby Vision fourCCs ('dvh1', 'dvhe')
        if subType == 0x64766831 || subType == 0x64766865 {
            return true
        }
        guard let extensions = CMFormatDescriptionGetExtensions(format) as? [String: Any] else { return false }
        if let tf = extensions[kCMFormatDescriptionExtension_TransferFunction as String] as? String {
            let hdrTransfers: Set<String> = [
                kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String,
                kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String,
                kCMFormatDescriptionTransferFunction_Linear as String
            ]
            if hdrTransfers.contains(tf) { return true }
        }
        return false
    }

    public static func poster(url: URL, maximumSize: CGSize = CGSize(width: 1160, height: 700)) async throws -> CGImage {
        try await PosterCache.shared.poster(for: url, maximumSize: maximumSize)
    }
}
