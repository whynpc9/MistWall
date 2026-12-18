import SwiftUI
import WallpaperCore

struct ArrangementView: View {
    let model: WallController
    @GestureState private var drag: DragGesture.Value?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Text("显示器排列").font(.system(size: 19, weight: .semibold))
                Text("点按选择，拖到另一屏交换壁纸").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button {
                    model.diagnosticsVisible.toggle()
                } label: {
                    Label(model.diagnosticsVisible ? "关闭诊断" : "诊断浮层",
                          systemImage: model.diagnosticsVisible ? "waveform.badge.xmark" : "waveform")
                }
                .help("在各显示器左上角实时显示分辨率、硬件绑定键、当前播放源、帧率与休眠状态")
                Button { model.identify() } label: {
                    Label("识别", systemImage: "number.square")
                }.help("在每块屏幕上短暂显示编号")
                exchangeMenu
            }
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
                                .accessibilityLabel("\(index + 1) 号屏，\(slot.monitor.name)，\(slot.assignment?.source.label ?? "系统壁纸")")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { model.selection = slot.id }
                                .help("\(slot.monitor.name) · \(slot.assignment?.source.label ?? "系统壁纸") · \(slot.status)")
                                .opacity(source == index ? 0.48 : 1)
                                .position(x: rect.midX, y: rect.midY)
                        }
                    }
                    if let drag, let source {
                        let ok = target.map { model.canSwap(model.slots[source], model.slots[$0]) } == true
                        Label(ok ? "松开交换" : "屏幕 \(source + 1)", systemImage: "arrow.left.arrow.right")
                            .font(.callout.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(ok ? accent : .black.opacity(0.8), in: .capsule)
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
            .frame(height: 218)
            .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 16))
        }
    }

    private var exchangeMenu: some View {
        Menu {
            if let source = model.selected {
                ForEach(model.slots.filter { $0 !== source }) { target in
                    Button {
                        model.swap(source, target)
                    } label: {
                        Text("\(model.number(of: target)) · \(target.monitor.name)　\(target.assignment?.source.label ?? "系统壁纸")")
                    }.disabled(!model.canSwap(source, target))
                }
            }
        } label: { Label("交换壁纸", systemImage: "arrow.left.arrow.right") }
        .fixedSize()
        .help("与另一块屏交换视频，保留各自的缩放和暂停状态")
    }
}

private struct ScreenTile: View {
    let slot: DisplaySlot
    let number: Int
    let selected: Bool
    let highlighted: Bool
    @State private var poster: CGImage?

    var body: some View {
        GeometryReader { geo in
            let shape = RoundedRectangle(cornerRadius: min(10, geo.size.height / 6))
            ZStack {
                Color.secondary.opacity(0.22)
                if let poster {
                    Image(decorative: poster, scale: 1).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    Image(systemName: slot.missingReason != nil ? "exclamationmark.triangle" : "display")
                        .foregroundStyle(slot.missingReason != nil ? .orange : .secondary)
                }
                if slot.monitor.isMain {
                    Capsule().fill(.white.opacity(0.95)).frame(width: geo.size.width * 0.47, height: 3)
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 6)
                }
                if geo.size.height >= 35 {
                    Text("\(number)").font(.system(size: 12, weight: .bold, design: .rounded))
                        .frame(width: 21, height: 21)
                        .background(selected ? accent : .black.opacity(0.68), in: .circle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(7)
                    if slot.missingReason != nil || slot.usingOfflineProxyFallback {
                        Image(systemName: "externaldrive.badge.exclamationmark").font(.caption2)
                            .frame(width: 20, height: 20).background(.orange.opacity(0.88), in: .circle)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(7)
                    } else if slot.reason != nil {
                        Image(systemName: "pause.fill").font(.caption)
                            .frame(width: 20, height: 20).background(.black.opacity(0.68), in: .circle)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(7)
                    }
                }
            }
            .foregroundStyle(.white)
            .clipShape(shape)
            .overlay(shape.strokeBorder(highlighted ? Color.mint : (selected ? accent : Color.primary.opacity(0.14)),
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
}
