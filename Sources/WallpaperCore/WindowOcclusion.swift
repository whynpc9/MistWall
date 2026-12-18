import CoreGraphics
import Foundation

/// Computes per-display desktop occlusion from on-screen window geometry without requiring Screen Recording permission.
public enum WindowOcclusion {
    /// Minimum fraction of a display's usable area (excluding menu bar and Dock) covered by opaque
    /// normal-layer windows to treat the wallpaper as occluded.
    public static let defaultThreshold: Double = 0.95

    public struct DisplayArea: Sendable, Equatable {
        public let id: String
        /// Display frame in AppKit coordinates (bottom-left origin of primary screen).
        public let frame: CGRect
        /// Usable display area in AppKit coordinates (typically `NSScreen.visibleFrame`).
        public let visibleFrame: CGRect

        public init(id: String, frame: CGRect, visibleFrame: CGRect) {
            self.id = id
            self.frame = frame
            self.visibleFrame = visibleFrame
        }
    }

    public struct WindowRect: Sendable, Equatable {
        public let bounds: CGRect
        public let layer: Int
        public let alpha: Double
        public let ownerPID: Int32

        public init(bounds: CGRect, layer: Int, alpha: Double, ownerPID: Int32) {
            self.bounds = bounds
            self.layer = layer
            self.alpha = alpha
            self.ownerPID = ownerPID
        }
    }

    /// Converts an AppKit screen rectangle (bottom-left origin on primary display) to CoreGraphics coordinates (top-left origin).
    public static func toCG(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Returns the exact fraction (`0.0 ... 1.0`) of `target` covered by the union of `coverRects`.
    public static func coveredFraction(of target: CGRect, by coverRects: [CGRect]) -> Double {
        guard target.width > 0, target.height > 0 else { return 0 }
        let clipped = coverRects.compactMap { rect -> CGRect? in
            let inter = rect.intersection(target)
            return (!inter.isNull && inter.width > 0 && inter.height > 0) ? inter : nil
        }
        guard !clipped.isEmpty else { return 0 }
        // Fast path: a single window already covers the entire target.
        let targetArea = Double(target.width * target.height)
        for rect in clipped {
            if Double(rect.width * rect.height) >= targetArea * 0.9999 { return 1 }
        }
        let xs = Array(Set(clipped.flatMap { [$0.minX, $0.maxX] })).sorted()
        let ys = Array(Set(clipped.flatMap { [$0.minY, $0.maxY] })).sorted()
        guard xs.count >= 2, ys.count >= 2 else { return 0 }
        var covered = 0.0
        for i in 0..<(xs.count - 1) {
            let x0 = xs[i], x1 = xs[i + 1]
            let midX = (x0 + x1) * 0.5
            let dx = Double(x1 - x0)
            // Pre-filter rectangles spanning this X strip.
            let active = clipped.filter { $0.minX <= midX && midX < $0.maxX }
            guard !active.isEmpty else { continue }
            for j in 0..<(ys.count - 1) {
                let y0 = ys[j], y1 = ys[j + 1]
                let midY = (y0 + y1) * 0.5
                if active.contains(where: { $0.minY <= midY && midY < $0.maxY }) {
                    covered += dx * Double(y1 - y0)
                }
            }
        }
        return min(1, covered / targetArea)
    }

    /// Evaluates which displays are occluded by opaque standard-layer windows (excluding `ignoringPID`).
    /// Also strips top menu-bar strips (`layer == 24`) on secondary displays whose `visibleFrame` still includes the menu bar.
    public static func occludedDisplays(
        displays: [DisplayArea],
        primaryHeight: CGFloat,
        windows: [WindowRect],
        ignoringPID: Int32,
        threshold: Double = defaultThreshold
    ) -> Set<String> {
        let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let menuBars = windows.filter { $0.layer == menuBarLevel && $0.bounds.height > 0 && $0.bounds.height <= 64 }
        let occluders = windows.compactMap { win -> CGRect? in
            guard win.ownerPID != ignoringPID,
                  win.layer >= 0, win.layer < 20,
                  win.alpha >= 0.99,
                  win.bounds.width > 1, win.bounds.height > 1 else { return nil }
            return win.bounds
        }
        guard !occluders.isEmpty else { return [] }

        var occluded = Set<String>()
        for display in displays {
            var usable = toCG(display.visibleFrame.isEmpty ? display.frame : display.visibleFrame,
                              primaryHeight: primaryHeight)
            guard usable.width > 0, usable.height > 0 else { continue }
            // Secondary displays may report `visibleFrame == frame` even when a translucent menu bar occupies the top ~30pt.
            for bar in menuBars {
                let overlap = bar.bounds.intersection(usable)
                if !overlap.isNull && overlap.width >= usable.width * 0.8 && abs(overlap.minY - usable.minY) <= 2 {
                    let trimmedHeight = usable.maxY - overlap.maxY
                    if trimmedHeight > 0 {
                        usable = CGRect(x: usable.minX, y: overlap.maxY, width: usable.width, height: trimmedHeight)
                    }
                }
            }
            if coveredFraction(of: usable, by: occluders) >= threshold {
                occluded.insert(display.id)
            }
        }
        return occluded
    }

    /// Reads the current on-screen window list from WindowServer (requires no Screen Recording permission).
    public static func currentOnScreenWindows() -> [WindowRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { info in
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let alpha = info[kCGWindowAlpha as String] as? Double,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            return WindowRect(bounds: bounds, layer: layer, alpha: alpha, ownerPID: pid)
        }
    }
}
