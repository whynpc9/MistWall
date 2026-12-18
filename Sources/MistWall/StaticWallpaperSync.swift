import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WallpaperCore

struct StaticWallpaperBackup: Equatable, Codable, Sendable {
    var url: URL
    var bookmark: Data?
    var scalingRawValue: UInt?
    var allowClipping: Bool?
}

/// Abstracts `NSWorkspace` desktop wallpaper queries/writes so tests never mutate the host's real system wallpaper.
@MainActor protocol DesktopWallpaperAdapting {
    func currentDesktopImage(for monitor: Monitor) -> StaticWallpaperBackup?
    func applyDesktopImage(url: URL, sizing: Sizing, to monitor: Monitor) throws -> Bool
    func restoreDesktopImage(_ backup: StaticWallpaperBackup, to monitor: Monitor) throws -> Bool
}

@MainActor struct SystemDesktopWallpaperAdapter: DesktopWallpaperAdapting {
    private func matchScreen(for monitor: Monitor) -> NSScreen? {
        if monitor.displayID != 0 {
            return NSScreen.screens.first { screen in
                let num = (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
                return num == monitor.displayID
            }
        }
        return NSScreen.screens.first { screen in
            abs(screen.frame.minX - monitor.frame.minX) < 1 &&
            abs(screen.frame.minY - monitor.frame.minY) < 1 &&
            abs(screen.frame.width - monitor.frame.width) < 1 &&
            abs(screen.frame.height - monitor.frame.height) < 1
        }
    }

    func currentDesktopImage(for monitor: Monitor) -> StaticWallpaperBackup? {
        guard let screen = matchScreen(for: monitor),
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let opts = NSWorkspace.shared.desktopImageOptions(for: screen)
        let scaling = (opts?[.imageScaling] as? NSNumber)?.uintValue
        let clipping = (opts?[.allowClipping] as? NSNumber)?.boolValue
        return StaticWallpaperBackup(
            url: url,
            bookmark: Source.makeBookmark(for: url),
            scalingRawValue: scaling,
            allowClipping: clipping
        )
    }

    func applyDesktopImage(url: URL, sizing: Sizing, to monitor: Monitor) throws -> Bool {
        guard let screen = matchScreen(for: monitor) else { return false }
        var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
        switch sizing {
        case .fill:
            options[.imageScaling] = NSImageScaling.scaleProportionallyUpOrDown.rawValue
            options[.allowClipping] = true
        case .fit:
            options[.imageScaling] = NSImageScaling.scaleProportionallyUpOrDown.rawValue
            options[.allowClipping] = false
        case .stretch:
            options[.imageScaling] = NSImageScaling.scaleAxesIndependently.rawValue
            options[.allowClipping] = false
        }
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
        return true
    }

    func restoreDesktopImage(_ backup: StaticWallpaperBackup, to monitor: Monitor) throws -> Bool {
        guard let screen = matchScreen(for: monitor) else { return false }
        var targetURL = backup.url
        if !FileManager.default.isReadableFile(atPath: targetURL.path), let bm = backup.bookmark {
            var stale = false
            if let resolved = try? URL(
                resolvingBookmarkData: bm,
                options: [.withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ), FileManager.default.isReadableFile(atPath: resolved.path) {
                targetURL = resolved
            }
        }
        guard FileManager.default.isReadableFile(atPath: targetURL.path) else { return false }
        var options: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
        if let scaling = backup.scalingRawValue {
            options[.imageScaling] = scaling
        }
        if let clipping = backup.allowClipping {
            options[.allowClipping] = clipping
        }
        try NSWorkspace.shared.setDesktopImageURL(targetURL, for: screen, options: options)
        return true
    }
}

/// Manages strictly opt-in first-frame synchronization to macOS static desktop wallpaper (for Mission Control thumbnails)
/// with automatic backup and reversible restoration of the user's original static wallpaper.
@MainActor final class StaticWallpaperSyncer {
    private let framesDirectory: URL
    private let adapter: any DesktopWallpaperAdapting

    init(root: URL, adapter: any DesktopWallpaperAdapting = SystemDesktopWallpaperAdapter()) {
        self.framesDirectory = root.appending(path: "StaticFrames", directoryHint: .isDirectory)
        self.adapter = adapter
    }

    func isManagedFrameURL(_ url: URL) -> Bool {
        let dirPath = framesDirectory.standardizedFileURL.path
        let targetPath = url.standardizedFileURL.path
        return targetPath.hasPrefix(dirPath + "/") || targetPath == dirPath
    }

    /// Ensures a valid backup of the user's original static wallpaper exists in `settings.staticWallpaperBackups`.
    /// Never overwrites an existing backup or records our own managed frame as a backup.
    func ensureBackup(for monitor: Monitor, settings: inout Settings) -> (hasBackup: Bool, newlyCaptured: Bool) {
        var backups = settings.staticWallpaperBackups ?? [:]
        if backups[monitor.id] != nil {
            return (true, false)
        }
        guard let current = adapter.currentDesktopImage(for: monitor), !isManagedFrameURL(current.url) else {
            return (false, false)
        }
        backups[monitor.id] = current
        settings.staticWallpaperBackups = backups
        return (true, true)
    }

    /// Generates and applies a fresh JPEG first-frame for `monitor`, checking `shouldCommit` after suspension
    /// so cancelled/superseded tasks never overwrite a restored desktop wallpaper.
    func applyFrame(
        from videoURL: URL,
        sizing: Sizing,
        for monitor: Monitor,
        shouldCommit: @MainActor () -> Bool
    ) async -> Bool {
        guard FileManager.default.isReadableFile(atPath: videoURL.path) else { return false }

        let maxDim = CGSize(
            width: min(3840, max(1920, monitor.pixels.width)),
            height: min(2160, max(1080, monitor.pixels.height))
        )
        guard let image = try? await Movie.poster(url: videoURL, maximumSize: maxDim) else {
            return false
        }
        guard !Task.isCancelled, shouldCommit() else {
            return false
        }

        let safeScreenToken = Self.safeFilenameToken(monitor.id)
        let fingerprint = PosterCache.sourceFingerprint(for: videoURL)
        // Unique filename per video ensures NSWorkspace/WallpaperAgent refreshes Mission Control thumbnails immediately.
        let frameURL = framesDirectory.appending(path: "\(safeScreenToken)-\(fingerprint).jpg")
        guard Self.writeJPEG(image, to: frameURL, directory: framesDirectory) else {
            return false
        }

        do {
            let applied = try adapter.applyDesktopImage(url: frameURL, sizing: sizing, to: monitor)
            if applied {
                removeStaleFrames(forScreenToken: safeScreenToken, keeping: frameURL)
                return true
            } else {
                try? FileManager.default.removeItem(at: frameURL)
                return false
            }
        } catch {
            try? FileManager.default.removeItem(at: frameURL)
            return false
        }
    }

    /// Restores the original backed-up static wallpaper for a single display; keeps the backup if restoration fails (e.g. offline drive).
    func restoreDisplay(_ monitor: Monitor, settings: inout Settings) -> Bool {
        let token = Self.safeFilenameToken(monitor.id)
        guard var backups = settings.staticWallpaperBackups, let backup = backups[monitor.id] else {
            removeStaleFrames(forScreenToken: token, keeping: nil)
            return false
        }
        guard (try? adapter.restoreDesktopImage(backup, to: monitor)) == true else {
            return false
        }
        backups.removeValue(forKey: monitor.id)
        settings.staticWallpaperBackups = backups.isEmpty ? nil : backups
        removeStaleFrames(forScreenToken: token, keeping: nil)
        if settings.staticWallpaperBackups == nil {
            cleanupFramesDirectoryIfEmpty()
        }
        return true
    }

    /// Restores all connected displays' original static wallpapers, preserving backups for any display that could not yet restore.
    func restoreAll(connectedMonitors: [Monitor], settings: inout Settings) -> Bool {
        var mutated = false
        var backups = settings.staticWallpaperBackups ?? [:]
        for monitor in connectedMonitors {
            let token = Self.safeFilenameToken(monitor.id)
            if let backup = backups[monitor.id] {
                if (try? adapter.restoreDesktopImage(backup, to: monitor)) == true {
                    backups.removeValue(forKey: monitor.id)
                    removeStaleFrames(forScreenToken: token, keeping: nil)
                    mutated = true
                }
            } else {
                removeStaleFrames(forScreenToken: token, keeping: nil)
            }
        }
        settings.staticWallpaperBackups = backups.isEmpty ? nil : backups
        if settings.staticWallpaperBackups == nil {
            try? FileManager.default.removeItem(at: framesDirectory)
        } else {
            cleanupFramesDirectoryIfEmpty()
        }
        return mutated
    }

    private func cleanupFramesDirectoryIfEmpty() {
        if let items = try? FileManager.default.contentsOfDirectory(atPath: framesDirectory.path), items.isEmpty {
            try? FileManager.default.removeItem(at: framesDirectory)
        }
    }

    private func removeStaleFrames(forScreenToken token: String, keeping activeURL: URL?) {
        let urls = try? FileManager.default.contentsOfDirectory(at: framesDirectory, includingPropertiesForKeys: nil)
        let keepPath = activeURL?.standardizedFileURL.path
        for url in urls ?? [] where url.lastPathComponent.hasPrefix(token + "-") {
            if url.standardizedFileURL.path != keepPath {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private static func safeFilenameToken(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(mapped)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL, directory: URL) -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appending(path: UUID().uuidString + ".tmp")
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return false
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.88]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
        try? FileManager.default.removeItem(at: url)
        do {
            try FileManager.default.moveItem(at: temp, to: url)
            return true
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
    }
}
