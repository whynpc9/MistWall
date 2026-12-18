import KubaiIcons
import SwiftUI
import WallpaperCore

struct ArrangementView: View {
    let model: WallController
    @GestureState private var drag: DragGesture.Value?

    private var swapHint: String {
        if model.slots.contains(where: { $0.assignment == nil }) {
            return localized("Click to select. Drag to swap. Empty displays fill and play the video.")
        }
        return localized("Click to select. Drag to swap. Each display keeps its scaling and pause state.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(localized("Display Arrangement")).font(.system(size: 16, weight: .semibold))
                    Text(swapHint)
                        .font(.system(size: 11)).foregroundStyle(Theme.supportingText)
                }
                Spacer(minLength: 10)
                Button { model.identify() } label: {
                    Label(localized("Identify"), systemImage: "number")
                }.controlSize(.small).help(localized("Briefly show a number on each display"))
                exchangeMenu
            }
            .tint(.primary)
            GeometryReader { geometry in
                let layout = ScreenLayout(displays: model.slots.map(\.monitor.frame), in: geometry.size)
                let source = drag.flatMap { layout.target(at: $0.startLocation) }
                let target = drag.flatMap { layout.target(at: $0.location) }
                ZStack(alignment: .topLeading) {
                    ForEach(Array(model.slots.enumerated()), id: \.element.id) { index, slot in
                        if layout.frames.indices.contains(index) {
                            let rect = layout.frames[index]
                            let isTarget = index == target && source.map { model.canSwap(model.slots[$0], slot) } == true
                            ScreenTile(slot: slot, number: index + 1,
                                       selected: slot.id == model.selected?.id, highlighted: isTarget)
                                .frame(width: rect.width, height: rect.height)
                                .contentShape(.rect)
                                .onTapGesture { model.selection = slot.id }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(displayLabel(slot, number: index + 1))
                                .accessibilityValue(slot.status)
                                .accessibilityAddTraits(slot.id == model.selected?.id ? .isSelected : [])
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { model.selection = slot.id }
                                .help("\(slot.monitor.name) · \(slot.activeSource?.label ?? localized("System Wallpaper")) · \(slot.status)")
                                .opacity(source == index ? 0.48 : 1)
                                .position(x: rect.midX, y: rect.midY)
                        }
                    }
                    if let drag, let source {
                        let ok = target.map { model.canSwap(model.slots[source], model.slots[$0]) } == true
                        let foreground = ok ? Theme.onAccent : Color.white
                        PanelLabel(title: ok ? localized("Release to swap") : localized("Screen \(source + 1)"),
                                   icon: .arrowLeftRight, size: 14, color: foreground)
                            .font(.callout.bold()).foregroundStyle(foreground)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(ok ? Theme.accent : .black.opacity(0.8), in: .capsule)
                            .allowsHitTesting(false)
                            .position(x: drag.location.x, y: drag.location.y - 14)
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 6)
                    .updating($drag) { value, state, _ in state = value }
                    .onEnded { value in
                        guard let source = layout.target(at: value.startLocation),
                              let target = layout.target(at: value.location),
                              model.slots.indices.contains(source), model.slots.indices.contains(target) else { return }
                        model.swap(model.slots[source], model.slots[target])
                    })
            }
            .padding(11)
            .frame(height: 206)
            .background(Theme.cardFill, in: .rect(cornerRadius: Theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).strokeBorder(Theme.cardStroke))
        }
    }

    private func displayLabel(_ slot: DisplaySlot, number: Int) -> String {
        let name = slot.monitor.name
        let source = slot.activeSource?.label ?? localized("System Wallpaper")
        return slot.monitor.isMain
            ? localized("Display \(number), Main, \(name), \(source)")
            : localized("Display \(number), \(name), \(source)")
    }

    private var exchangeMenu: some View {
        Menu {
            if let source = model.selected {
                ForEach(model.slots.filter { $0 !== source }) { target in
                    Button {
                        model.swap(source, target)
                    } label: {
                        Text("\(model.number(of: target)) · \(target.monitor.name)　\(target.activeSource?.label ?? localized("System Wallpaper"))")
                    }.disabled(!model.canSwap(source, target))
                }
            }
        } label: { Label(localized("Swap Wallpapers"), systemImage: "arrow.left.arrow.right") }
        .controlSize(.small)
        .fixedSize()
        .help(localized("Swap videos while keeping scaling and pause settings. Empty displays fill and play the video."))
    }
}

private struct ScreenTile: View {
    let slot: DisplaySlot
    let number: Int
    let selected: Bool
    let highlighted: Bool
    @State private var poster: CGImage?
    @State private var hovering = false

    var body: some View {
        GeometryReader { geo in
            let shape = RoundedRectangle(cornerRadius: min(10, geo.size.height / 6))
            ZStack {
                Color.secondary.opacity(0.22)
                if let poster {
                    Image(decorative: poster, scale: 1).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    PanelIcon(name: slot.missingReason != nil ? .triangleAlert : .monitor, size: 20,
                              color: slot.missingReason != nil ? Theme.caution : .secondary)
                }
                if slot.monitor.isMain {
                    Rectangle().fill(.white.opacity(0.42)).frame(height: 3)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, selected || highlighted ? 3 : 1)
                }
                if hovering, slot.assignment != nil, slot.canTransfer,
                   geo.size.height >= 72, geo.size.width >= 110 {
                    Label(localized("Drag to swap"), systemImage: "arrow.left.arrow.right")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.black.opacity(0.68), in: .capsule)
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 9)
                }
                if geo.size.height >= 35, geo.size.width >= 35 {
                    caption(in: geo.size)
                }
            }
            .foregroundStyle(.white)
            .clipShape(shape)
            .onHover { hovering = $0 }
            .overlay(shape.strokeBorder(highlighted ? Theme.caution : (selected ? Theme.accent : Color.primary.opacity(0.14)),
                                        lineWidth: highlighted || selected ? 3 : 1))
            .shadow(color: .black.opacity(0.11), radius: 3, y: 2)
        }
        .task(id: slot.currentURL) {
            poster = nil
            guard let url = slot.currentURL else { return }
            let next = try? await Movie.poster(url: url, maximumSize: CGSize(width: 440, height: 300))
            if !Task.isCancelled { poster = next }
        }
    }

    private func caption(in size: CGSize) -> some View {
        let showMain = slot.monitor.isMain && size.width >= 98
        let showTitle = size.height >= 72 && size.width >= (showMain ? 224 : 182)
            && slot.info != nil && slot.missingReason == nil && !slot.loading
        return HStack(spacing: 6) {
            Text("\(number)").font(.system(size: 12, weight: .bold, design: .rounded))
                .frame(width: 21, height: 21)
                .foregroundStyle(selected ? Theme.onAccent : .white)
                .background(selected ? Theme.accent : .black.opacity(0.68), in: .circle)
            if showMain {
                Text(localized("Main")).font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6).frame(height: 19)
                    .background(.black.opacity(0.62), in: .capsule)
                    .fixedSize()
            }
            if showTitle, let source = slot.activeSource {
                Text(source.label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
            }
            Spacer(minLength: 0)
            if slot.missingReason != nil || slot.usingOfflineProxyFallback {
                if size.width >= 64 {
                    PanelIcon(name: .hardDrive, size: 12, color: .black.opacity(0.78))
                        .frame(width: 20, height: 20)
                        .background(Theme.OnMedia.caution.opacity(0.9), in: .circle)
                }
            } else if slot.info != nil, !slot.loading, size.width >= (showMain ? 166 : 120) {
                HStack(spacing: 4) {
                    Circle().fill(slot.reason == nil ? Theme.OnMedia.accent : .white.opacity(0.8))
                        .frame(width: 6, height: 6)
                    Text(slot.reason == nil ? localized("Playing") : localized("Paused"))
                        .font(.system(size: 10, weight: .medium))
                }
                .padding(.horizontal, 7).frame(height: 21)
                .background(.black.opacity(0.68), in: .capsule)
                .fixedSize()
            }
        }
        .padding(7)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .background(alignment: .bottom) {
            if showTitle {
                LinearGradient(colors: [.clear, .black.opacity(0.82)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 52)
            }
        }
    }
}
