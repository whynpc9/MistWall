import AppKit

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
    private var panels: [NSPanel] = []
    private var dismissal: Task<Void, Never>?

    func show(_ monitors: [Monitor]) {
        hide()
        for (index, monitor) in monitors.enumerated() {
            let rect = CGRect(x: monitor.frame.midX - 92, y: monitor.frame.midY - 65, width: 184, height: 130)
            let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.identifier = NSUserInterfaceItemIdentifier("MistWallIdentify-\(index + 1)")
            panel.title = "显示器 \(index + 1)"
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
            panels.append(panel)
        }
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            self?.hide()
        }
    }

    func hide() {
        dismissal?.cancel()
        dismissal = nil
        panels.forEach { $0.close() }
        panels.removeAll()
    }
}
