import AppKit
import WallpaperCore

/// AppKit uses a lower-left origin. SwiftUI's local y-axis points downwards.
struct ScreenLayout {
    let frames: [CGRect]

    init(displays: [CGRect], in size: CGSize, gap: CGFloat = 6) {
        let union = displays.reduce(CGRect.null) { $0.union($1) }
        guard !union.isEmpty, size.width > 0, size.height > 0 else { frames = []; return }
        let scale = min(size.width / union.width, size.height / union.height)
        let x = (size.width - union.width * scale) * 0.5
        let y = (size.height - union.height * scale) * 0.5
        frames = displays.map {
            let width = $0.width * scale
            let height = $0.height * scale
            let inset = min(gap / 2, min(width, height) / 6)
            return CGRect(x: x + ($0.minX - union.minX) * scale, y: y + (union.maxY - $0.maxY) * scale,
                          width: width, height: height).insetBy(dx: inset, dy: inset)
        }
    }

    func target(at point: CGPoint) -> Int? { frames.firstIndex { $0.contains(point) } }
}

@MainActor final class ScreenIdentifiers {
    private var identifyPanels: [NSPanel] = []
    private var dismissal: Task<Void, Never>?

    private var diagnosticPanels: [(panel: NSPanel, label: NSTextField)] = []
    private var diagnosticRefresh: Task<Void, Never>?

    func show(_ monitors: [Monitor]) {
        hideIdentify()
        for (index, monitor) in monitors.enumerated() {
            let rect = CGRect(x: monitor.frame.midX - 92, y: monitor.frame.midY - 65, width: 184, height: 130)
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.identifier = NSUserInterfaceItemIdentifier("MistWallIdentify-\(index + 1)")
            panel.title = localized("Display \(index + 1)")
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .floating
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let background = NSView(frame: CGRect(origin: .zero, size: rect.size))
            background.wantsLayer = true
            background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
            background.layer?.cornerRadius = 26
            let label = NSTextField(labelWithString: String(index + 1))
            label.font = .systemFont(ofSize: 70, weight: .semibold)
            label.textColor = .white
            label.sizeToFit()
            label.setFrameOrigin(NSPoint(x: (rect.width - label.frame.width) / 2, y: 32))
            background.addSubview(label)
            let title = NSTextField(labelWithString: monitor.name)
            title.frame = CGRect(x: 5, y: 14, width: 174, height: 19)
            title.alignment = .center
            title.lineBreakMode = .byTruncatingTail
            title.textColor = .white
            background.addSubview(title)
            panel.contentView = background
            panel.setFrame(rect, display: true)
            panel.orderFrontRegardless()
            identifyPanels.append(panel)
        }
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            self?.hideIdentify()
        }
    }

    func hide() {
        hideIdentify()
    }

    func hideIdentify() {
        dismissal?.cancel()
        dismissal = nil
        identifyPanels.forEach { $0.close() }
        identifyPanels.removeAll()
    }

    func showDiagnostics(for slots: [DisplaySlot]) {
        hideDiagnostics()
        let cardWidth: CGFloat = 404
        let cardHeight: CGFloat = 146
        for (index, slot) in slots.enumerated() {
            let visible = slot.monitor.visibleFrame
            let rect = CGRect(
                x: visible.minX + 20,
                y: visible.maxY - cardHeight - 20,
                width: cardWidth,
                height: cardHeight
            )
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.identifier = NSUserInterfaceItemIdentifier("MistWallDiagnostics-\(index + 1)")
            panel.title = localized("Diagnostics \(index + 1)")
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .floating
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

            let background = NSView(frame: CGRect(origin: .zero, size: rect.size))
            background.wantsLayer = true
            background.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
            background.layer?.cornerRadius = 14
            background.layer?.borderWidth = 1
            background.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor

            let text = NSTextField(wrappingLabelWithString: Self.diagnosticSummary(index: index + 1, slot: slot))
            text.font = .monospacedSystemFont(ofSize: 11.5, weight: .medium)
            text.textColor = .white
            text.frame = CGRect(x: 14, y: 12, width: cardWidth - 28, height: cardHeight - 24)
            background.addSubview(text)

            panel.contentView = background
            panel.setFrame(rect, display: true)
            panel.orderFrontRegardless()
            diagnosticPanels.append((panel, text))
        }

        diagnosticRefresh = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1.0)) } catch { return }
                guard let self, self.diagnosticPanels.count == slots.count else { return }
                for (index, slot) in slots.enumerated() {
                    self.diagnosticPanels[index].label.stringValue = Self.diagnosticSummary(index: index + 1, slot: slot)
                }
            }
        }
    }

    func hideDiagnostics() {
        diagnosticRefresh?.cancel()
        diagnosticRefresh = nil
        diagnosticPanels.forEach { $0.panel.close() }
        diagnosticPanels.removeAll()
    }

    func hideAll() {
        hideIdentify()
        hideDiagnostics()
    }

    static func diagnosticSummary(index: Int, slot: DisplaySlot) -> String {
        let mon = slot.monitor
        let header = "#\(index) \(mon.name)\(mon.isMain ? " [\(localized("Main"))]" : "")"
        let res = localized("Pixels \(Int(mon.pixels.width))×\(Int(mon.pixels.height)) · Points \(Int(mon.frame.width))×\(Int(mon.frame.height)) · \(mon.hardwareID ?? mon.id.prefix(12).description)")

        guard let assignment = slot.assignment else {
            return localized("\(header)\n\(res)\nStatus: System wallpaper (no video)")
        }

        let modeLabel: String
        if slot.usingOfflineProxyFallback {
            modeLabel = localized("Offline · Copy (\(assignment.preset.title))")
        } else if assignment.useProxy {
            modeLabel = localized("Economy copy (\(assignment.preset.title))")
        } else {
            modeLabel = localized("Original")
        }

        let isDarkVariant = assignment.usesDarkVariant(darkAppearance: slot.darkAppearance)
        let activeLabel = (slot.activeSource ?? assignment.source).label + (isDarkVariant ? " 🌙" : "")
        let specLine: String
        if let info = slot.info {
            let liveFPS = slot.player?.renderedFPS.map { String(format: localized(" · Measured %.1f fps"), $0) } ?? ""
            let hw = info.supportsHardware ? localized("HW") : localized("SW")
            specLine = "\(activeLabel) [\(modeLabel)]\n\(Int(info.size.width))×\(Int(info.size.height)) · \(info.codecName) · \(String(format: "%.0f", info.fps))fps\(liveFPS) · \(hw)"
        } else {
            specLine = localized("\(activeLabel) [\(modeLabel)]\nSpecs unavailable")
        }

        var latency = ""
        if let first = slot.player?.firstFrameLatencyMs {
            latency += String(format: localized(" · First frame %.0f ms"), first)
        }
        if let wake = slot.player?.lastWakeLatencyMs {
            latency += String(format: localized(" · Wake %.0f ms"), wake)
        }
        let stateLine = localized("Status: \(slot.status)\(latency)")
        return "\(header)\n\(res)\n\(specLine)\n\(stateLine)"
    }
}
