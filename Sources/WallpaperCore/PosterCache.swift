import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Disk- and memory-backed thumbnail cache for poster previews and zero-spike occlusion freeze frames.
public actor PosterCache {
    public static let shared = PosterCache(
        directory: URL.cachesDirectory.appending(path: "MistWall/Posters", directoryHint: .isDirectory)
    )

    private let directory: URL
    private var memory: [String: CGImage] = [:]
    private var order: [String] = []
    private let maxMemoryEntries: Int

    public init(directory: URL, maxMemoryEntries: Int = 16) {
        self.directory = directory
        self.maxMemoryEntries = max(2, maxMemoryEntries)
    }

    public func poster(for url: URL, maximumSize: CGSize = CGSize(width: 1160, height: 700)) async throws -> CGImage {
        let bucket = Int(max(maximumSize.width, maximumSize.height).rounded())
        let key = Self.cacheKey(for: url, bucket: bucket)
        if let hit = memory[key] {
            return hit
        }
        let diskURL = directory.appending(path: key + ".jpg")
        if let diskImage = Self.readJPEG(at: diskURL) {
            storeInMemory(diskImage, forKey: key)
            return diskImage
        }
        let generated = try await Self.generate(url: url, maximumSize: maximumSize)
        storeInMemory(generated, forKey: key)
        Self.writeJPEG(generated, to: diskURL, directory: directory)
        return generated
    }

    public func cachedMemoryPoster(for url: URL, bucket: Int = 960) -> CGImage? {
        let key = Self.cacheKey(for: url, bucket: bucket)
        return memory[key]
    }

    public func clearMemory() {
        memory.removeAll()
        order.removeAll()
    }

    private func storeInMemory(_ image: CGImage, forKey key: String) {
        if memory[key] == nil {
            order.append(key)
            while order.count > maxMemoryEntries {
                let evicted = order.removeFirst()
                memory.removeValue(forKey: evicted)
            }
        }
        memory[key] = image
    }

    public nonisolated static func sourceFingerprint(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        let values = try? standardized.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let raw = "\(standardized.path)|\(size)|\(mtime)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func cacheKey(for url: URL, bucket: Int) -> String {
        "\(sourceFingerprint(for: url))-\(bucket)"
    }

    private nonisolated static func generate(url: URL, maximumSize: CGSize) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        return try await generator.image(at: .zero).image
    }

    private nonisolated static func readJPEG(at url: URL) -> CGImage? {
        guard FileManager.default.isReadableFile(atPath: url.path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private nonisolated static func writeJPEG(_ image: CGImage, to url: URL, directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appending(path: UUID().uuidString + ".tmp")
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        if CGImageDestinationFinalize(dest) {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.moveItem(at: temp, to: url)
        } else {
            try? FileManager.default.removeItem(at: temp)
        }
    }
}
