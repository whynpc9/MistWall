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
        /// True when `NSWindow.occlusionState` already proved the desktop window is completely hidden (e.g. native full-screen Space).
        public let alreadyHiddenByWindowServer: Bool

        public init(id: String, frame: CGRect, visibleFrame: CGRect, alreadyHiddenByWindowServer: Bool = false) {
            self.id = id
            self.frame = frame
            self.visibleFrame = visibleFrame
            self.alreadyHiddenByWindowServer = alreadyHiddenByWindowServer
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

    private struct SweepEvent {
        let x: Double
        let y0: Int
        let y1: Int
        let delta: Int
    }

    /// Converts an AppKit screen rectangle (bottom-left origin on primary display) to CoreGraphics coordinates (top-left origin).
    public static func toCG(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Returns the exact fraction (`0.0 ... 1.0`) of `target` covered by the union of `coverRects`
    /// using a true `O(N log N)` X-event sweep line with a Y-interval segment tree.
    public static func coveredFraction(of target: CGRect, by coverRects: [CGRect]) -> Double {
        guard target.width > 0, target.height > 0 else { return 0 }
        let clipped = coverRects.compactMap { rect -> CGRect? in
            let inter = rect.intersection(target)
            return (!inter.isNull && inter.width > 0 && inter.height > 0) ? inter : nil
        }
        guard !clipped.isEmpty else { return 0 }
        let targetArea = Double(target.width * target.height)
        for rect in clipped {
            if Double(rect.width * rect.height) >= targetArea * 0.9999 { return 1 }
        }

        var rawYs = [Double]()
        rawYs.reserveCapacity(clipped.count * 2)
        for rect in clipped {
            rawYs.append(Double(rect.minY))
            rawYs.append(Double(rect.maxY))
        }
        rawYs.sort()
        var ys = [Double]()
        ys.reserveCapacity(rawYs.count)
        for y in rawYs {
            if ys.last != y { ys.append(y) }
        }
        let m = ys.count - 1
        guard m >= 1 else { return 0 }

        func yIndex(_ value: Double) -> Int {
            var lo = 0
            var hi = ys.count - 1
            while lo < hi {
                let mid = (lo + hi) >> 1
                if ys[mid] < value { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        var events = [SweepEvent]()
        events.reserveCapacity(clipped.count * 2)
        for rect in clipped {
            let y0 = yIndex(Double(rect.minY))
            let y1 = yIndex(Double(rect.maxY))
            guard y0 < y1 else { continue }
            events.append(SweepEvent(x: Double(rect.minX), y0: y0, y1: y1, delta: 1))
            events.append(SweepEvent(x: Double(rect.maxX), y0: y0, y1: y1, delta: -1))
        }
        guard events.count >= 2 else { return 0 }
        events.sort { $0.x < $1.x }

        var counts = [Int](repeating: 0, count: 4 * m)
        var lengths = [Double](repeating: 0, count: 4 * m)

        func update(_ node: Int, _ left: Int, _ right: Int, _ ql: Int, _ qr: Int, _ delta: Int) {
            if ql <= left && right <= qr {
                counts[node] += delta
            } else {
                let mid = (left + right) >> 1
                let lc = node << 1
                let rc = lc | 1
                if ql < mid { update(lc, left, mid, ql, qr, delta) }
                if qr > mid { update(rc, mid, right, ql, qr, delta) }
            }
            if counts[node] > 0 {
                lengths[node] = ys[right] - ys[left]
            } else if right - left == 1 {
                lengths[node] = 0
            } else {
                lengths[node] = lengths[node << 1] + lengths[(node << 1) | 1]
            }
        }

        var covered = 0.0
        var prevX = events[0].x
        var i = 0
        while i < events.count {
            let curX = events[i].x
            let dx = curX - prevX
            if dx > 0 {
                covered += dx * lengths[1]
                prevX = curX
            }
            while i < events.count && events[i].x == curX {
                let e = events[i]
                update(1, 0, m, e.y0, e.y1, e.delta)
                i += 1
            }
        }
        return min(1, covered / targetArea)
    }

    /// Computes a lightweight FNV-1a geometry fingerprint over relevant windows to drive adaptive polling backoff.
    public static func geometrySignature(windows: [WindowRect], ignoringPID: Int32) -> UInt64 {
        let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var hash: UInt64 = 14695981039346656037
        func mix(_ value: Int64) {
            let bits = UInt64(bitPattern: value)
            hash ^= bits
            hash &*= 1099511628211
        }
        for win in windows where win.ownerPID != ignoringPID {
            let isMenu = win.layer == menuBarLevel && win.bounds.height <= 64
            let isNormal = win.layer >= 0 && win.layer < 20 && win.alpha >= 0.99
            guard isMenu || isNormal else { continue }
            mix(Int64(win.ownerPID))
            mix(Int64(win.layer))
            mix(Int64(win.bounds.origin.x.rounded()))
            mix(Int64(win.bounds.origin.y.rounded()))
            mix(Int64(win.bounds.size.width.rounded()))
            mix(Int64(win.bounds.size.height.rounded()))
        }
        return hash
    }

    /// Minimum fraction of a display's full frame covered by a Dock Mission Control overlay (`layer == 18`)
    /// to treat Mission Control / App Exposé as active on that display.
    public static let missionControlLayer: Int = 18
    public static let missionControlCoverageThreshold: Double = 0.90

    /// Returns the display IDs where macOS Mission Control / App Exposé is currently active,
    /// detected via Dock's full-display `layer == 18` overlay window (no Screen Recording permission required).
    public static func missionControlDisplays(
        displays: [DisplayArea],
        primaryHeight: CGFloat,
        windows: [WindowRect],
        dockPID: Int32?
    ) -> Set<String> {
        guard let dockPID, dockPID > 0 else { return [] }
        let overlays = windows.compactMap { win -> CGRect? in
            guard win.ownerPID == dockPID,
                  win.layer == missionControlLayer,
                  win.alpha >= 0.99,
                  win.bounds.width > 1, win.bounds.height > 1 else { return nil }
            return win.bounds
        }
        guard !overlays.isEmpty else { return [] }

        var active = Set<String>()
        for display in displays {
            let cgFrame = toCG(display.frame, primaryHeight: primaryHeight)
            guard cgFrame.width > 0, cgFrame.height > 0 else { continue }
            if coveredFraction(of: cgFrame, by: overlays) >= missionControlCoverageThreshold {
                active.insert(display.id)
            }
        }
        return active
    }

    /// Evaluates which displays are occluded by opaque standard-layer windows (excluding `ignoringPID` and `dockPID`).
    /// Also strips top menu-bar strips (`layer == 24`) on secondary displays whose `visibleFrame` still includes the menu bar.
    /// During Mission Control (when macOS shrinks normal windows' reported bounds), `allowMissionControlPlayback == true`
    /// treats visible displays as unoccluded so playback resumes, whereas `allowMissionControlPlayback == false` preserves
    /// `previouslyOccluded` so hibernated screens stay on their static poster backdrop without waking decoders.
    public static func occludedDisplays(
        displays: [DisplayArea],
        primaryHeight: CGFloat,
        windows: [WindowRect],
        ignoringPID: Int32,
        dockPID: Int32? = nil,
        allowMissionControlPlayback: Bool = false,
        previouslyOccluded: Set<String> = [],
        threshold: Double = defaultThreshold
    ) -> Set<String> {
        let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        let menuBars = windows.filter { $0.layer == menuBarLevel && $0.bounds.height > 0 && $0.bounds.height <= 64 }
        let occluders = windows.compactMap { win -> CGRect? in
            guard win.ownerPID != ignoringPID,
                  win.ownerPID != dockPID,
                  win.layer >= 0, win.layer < 20,
                  win.alpha >= 0.99,
                  win.bounds.width > 1, win.bounds.height > 1 else { return nil }
            return win.bounds
        }
        let mcDisplays = missionControlDisplays(
            displays: displays,
            primaryHeight: primaryHeight,
            windows: windows,
            dockPID: dockPID
        )

        var occluded = Set<String>()
        for display in displays {
            if display.alreadyHiddenByWindowServer {
                occluded.insert(display.id)
                continue
            }
            if mcDisplays.contains(display.id) {
                if allowMissionControlPlayback {
                    continue
                }
                if previouslyOccluded.contains(display.id) {
                    occluded.insert(display.id)
                    continue
                }
            }
            guard !occluders.isEmpty else { continue }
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

    /// Seconds elapsed since any keyboard, mouse, or scroll input across the active GUI session.
    public static func userIdleSeconds() -> TimeInterval {
        let events: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        var minimum = TimeInterval.greatestFiniteMagnitude
        for type in events {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
            if seconds.isFinite && seconds >= 0 && seconds < minimum {
                minimum = seconds
            }
        }
        return minimum.isFinite ? minimum : 0
    }
}
