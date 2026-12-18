import AVFoundation
import VideoToolbox

public enum MovieError: LocalizedError {
    case missing, invalid, exportUnavailable, playback
    public var errorDescription: String? {
        switch self {
        case .missing: "找不到视频或没有读取权限，请重新选择。"
        case .invalid: "无法播放此视频，请选择本地 MP4 或 MOV 视频。"
        case .exportUnavailable: "无法为此视频生成节能副本。"
        case .playback: "视频播放失败，请更换视频或重试。"
        }
    }
}

public struct MovieInfo: Equatable, Sendable {
    public let size: CGSize
    public let fps: Float
    public let codec: FourCharCode
    public let duration: Double
    public let hasAudio: Bool

    public var codecName: String {
        switch codec {
        case kCMVideoCodecType_H264: "H.264"
        case kCMVideoCodecType_HEVC: "HEVC"
        case kCMVideoCodecType_AV1: "AV1"
        default: String(decoding: (0..<4).reversed().map { UInt8(truncatingIfNeeded: codec >> ($0*8)) }, as: UTF8.self)
        }
    }

    public var supportsHardware: Bool { VTIsHardwareDecodeSupported(codec) }

    public var needsProxy: Bool {
        max(size.width, size.height) > 1920 || min(size.width, size.height) > 1080 ||
        fps > 24.1 || !supportsHardware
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
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable),
              let track = try await asset.loadTracks(withMediaType: .video).first else { throw MovieError.invalid }
        let (size, tx, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let rect = CGRect(origin: .zero, size: size).applying(tx).standardized
        let range = try await track.load(.timeRange)
        guard rect.width >= 2, rect.height >= 2, range.duration.seconds.isFinite, range.duration.seconds > 0,
              let format = try await track.load(.formatDescriptions).first else { throw MovieError.invalid }
        let audio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        self.info = MovieInfo(size: rect.size, fps: rate, codec: format.mediaSubType.rawValue,
                              duration: range.duration.seconds, hasAudio: audio)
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

    public static func poster(url: URL, maximumSize: CGSize = CGSize(width: 1160, height: 700)) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        return try await generator.image(at: .zero).image
    }
}
