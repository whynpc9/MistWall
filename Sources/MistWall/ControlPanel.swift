import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WallpaperCore

let accent = Color(red: 0.09, green: 0.51, blue: 0.53)

struct ControlPanel: View {
    static func size(multiple: Bool) -> CGSize {
        multiple ? CGSize(width: 958, height: 704) : CGSize(width: 792, height: 558)
    }
    private var multiple: Bool { model.slots.count > 1 }
    let onModeChange: (Bool) -> Void
    let model: WallController

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: multiple ? 240 : 224).background(.regularMaterial)
            Divider()
            VStack(spacing: 0) {
                if multiple {
                    ArrangementView(model: model)
                        .id(model.slots.map(\.id))
                        .padding(.horizontal, 26).padding(.top, 27)
                }
                if let slot = model.selected {
                    DetailView(slot: slot, allPaused: model.settings.allPaused,
                               number: multiple ? model.number(of: slot) : nil) {
                        model.set(\.allPaused, false)
                    }.id(slot.id)
                } else {
                    ContentUnavailableView("未检测到显示器", systemImage: "display")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
        }
        .tint(accent)
        .frame(width: Self.size(multiple: multiple).width, height: Self.size(multiple: multiple).height)
        .onChange(of: multiple) { _, now in onModeChange(now) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text("岚映").font(.system(size: 21, weight: .semibold))
                    Text("MistWall").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }.padding(.leading, 16).padding(.top, 40).padding(.bottom, 23)
            Text(multiple ? "显示器  ·  \(model.slots.count)" : "显示器").font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 23)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(model.slots.enumerated()), id: \.element.id) { index, slot in
                        let active = slot.id == model.selected?.id
                        Button { model.selection = slot.id } label: {
                            HStack(spacing: 11) {
                                Image(systemName: slot.monitor.builtIn ? "laptopcomputer" : "display")
                                    .font(.system(size: 21)).frame(width: 28)
                                    .foregroundStyle(active ? accent : .secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text((model.slots.count > 1 ? "\(index+1) · " : "") + slot.monitor.name)
                                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    if multiple {
                                        Text(slot.assignment?.source.label ?? "系统壁纸")
                                            .font(.callout).lineLimit(1).truncationMode(.middle)
                                            .foregroundStyle(.secondary)
                                    }
                                    let size = slot.monitor.pixels
                                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                                        .foregroundStyle(.secondary).font(.caption).monospacedDigit()
                                }
                                Spacer(minLength: 0)
                                if slot.info != nil {
                                    Circle().fill(slot.reason == nil ? accent : Color.secondary)
                                        .frame(width: 6, height: 6).help(slot.status)
                                }
                            }
                            .padding(.horizontal, 11).frame(height: multiple ? 69 : 49).contentShape(.rect)
                            .background(active ? accent.opacity(0.14) : .clear, in: .rect(cornerRadius: 11))
                        }.buttonStyle(.plain)
                            .help("\(slot.monitor.name) · \(slot.assignment?.source.label ?? "系统壁纸") · \(slot.status)")
                    }
                }.padding(.horizontal, 12)
            }.padding(.top, 9)
            if let error = model.fileError {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 18)
            }
            VStack(spacing: 12) {
                if multiple && (model.slots.contains(where: { $0.assignment?.proxy != nil }) || !model.economyCandidates().isEmpty) {
                    Menu {
                        let candidates = model.economyCandidates().count
                        if candidates > 0 {
                            Button {
                                model.enableEconomyForAll()
                            } label: {
                                Text("全部启用节能副本（\(candidates) 屏）")
                            }
                        }
                        ForEach([true, false], id: \.self) { useCopy in
                            let count = model.switchable(toEconomy: useCopy).count
                            Button {
                                model.switchCachedMovies(toEconomy: useCopy)
                            } label: {
                                Text((useCopy ? "仅切换已有副本" : "切回原片") + "（\(count) 屏）")
                            }.disabled(count == 0)
                        }
                    } label: {
                        Label("批量切换画质", systemImage: "rectangle.on.rectangle")
                    }
                    .tint(.primary).help("批量切换或按顺序为高负载屏幕生成并启用节能副本")
                }
                policy("被窗口遮挡时暂停", \.pauseWhenCovered)
                    .help("全屏或最大化窗口遮挡桌面时自动暂停，并延迟释放解码缓存")
                policy("使用电池时暂停", \.pauseOnBattery)
                policy("低电量模式时暂停", \.pauseOnLowPower)
                Divider()
                HStack {
                    Button { model.set(\.allPaused, !model.settings.allPaused) } label: {
                        Label(model.settings.allPaused ? "继续全部" : "暂停全部",
                              systemImage: model.settings.allPaused ? "play.fill" : "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large).disabled(!model.assigned && !model.settings.allPaused)
                    Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                        .help("退出岚映并恢复系统壁纸").controlSize(.large)
                }.tint(.primary)
            }
            .padding(.horizontal, 20).padding(.bottom, 22)
        }
    }

    private func policy(_ label: String, _ key: WritableKeyPath<Settings, Bool>) -> some View {
        Toggle(label, isOn: Binding(get: { model.settings[keyPath: key] }, set: { model.set(key, $0) }))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DetailView: View {
    let slot: DisplaySlot
    let allPaused: Bool
    let number: Int?
    let resumeAll: () -> Void
    @State private var poster: CGImage?
    @State private var targeted = false

    private var busy: Bool { slot.loading || slot.progress != nil }
    private var preview: URL { slot.currentURL ?? Source.sample.url }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let number {
                    Text("\(number)").font(.body.bold()).foregroundStyle(.white)
                        .frame(width: 23, height: 23).background(accent, in: .circle)
                    Text(slot.monitor.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    if slot.monitor.isMain {
                        Text("主显示器").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("动态壁纸").font(.system(size: 21, weight: .semibold))
                }
                Spacer()
                if slot.assignment != nil {
                    Button("恢复系统壁纸") { slot.clear() }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }.frame(height: 32).padding(.bottom, 12)

            if number != nil {
                HStack(spacing: 24) {
                    artwork.frame(width: 368, height: 207)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("视频来源").foregroundStyle(.secondary).font(.callout)
                        chooseButton
                        sampleButton
                        Spacer(minLength: 4)
                        if slot.info != nil {
                            Text("画面比例").foregroundStyle(.secondary).font(.callout)
                            sizingPicker
                        } else {
                            Text("也可以把视频拖到左侧预览").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 207).padding(.bottom, 20)
            } else {
                artwork.frame(height: 260)
                HStack {
                    chooseButton
                    sampleButton
                    Spacer()
                    if slot.info != nil { sizingPicker.frame(width: 173) }
                    else { Text("也可拖入本地视频").foregroundStyle(.secondary).font(.callout) }
                }.padding(.vertical, 17)
            }
            Divider()
            Spacer(minLength: 6)
            economy
            Spacer(minLength: 5)
        }
        .padding(.horizontal, number == nil ? 28 : 26)
        .padding(.top, number == nil ? 27 : 18).padding(.bottom, 10)
        .task(id: preview) {
            poster = nil
            let next = try? await Movie.poster(url: preview)
            if !Task.isCancelled { poster = next }
        }
        .alert("未能应用壁纸", isPresented: Binding(get: { slot.error != nil }, set: { if !$0 { slot.error = nil } })) {
            Button("好", role: .cancel) { slot.error = nil }
        } message: { Text(slot.error ?? "") }
    }

    private var chooseButton: some View {
        Button(action: { choose() }) {
            Label("选择视频…", systemImage: "folder").frame(minWidth: 102, maxWidth: number == nil ? nil : .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
    }

    @ViewBuilder private var sampleButton: some View {
        if slot.info == nil || slot.assignment?.source != .sample {
            Button { slot.select(.sample) } label: {
                Text("使用内置壁纸").frame(maxWidth: number == nil ? nil : .infinity)
            }.controlSize(.large).disabled(busy).tint(.primary)
        }
    }

    private var sizingPicker: some View {
        Picker("画面比例", selection: Binding(get: { slot.assignment?.sizing ?? .fill },
                                            set: { slot.setSizing($0) })) {
            ForEach(Sizing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden().pickerStyle(.segmented).disabled(busy)
    }

    private var artwork: some View {
        ZStack {
            Color.black.opacity(0.9)
            if let poster {
                GeometryReader { proxy in
                    Image(decorative: poster, scale: 1)
                        .resizable()
                        .aspectRatio(slot.assignment?.sizing == .stretch ? proxy.size.width / proxy.size.height : nil,
                                     contentMode: slot.assignment?.sizing == .fit ? .fit : .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            LinearGradient(colors: [.clear, .black.opacity(0.69)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading) {
                HStack(spacing: 6) {
                    Circle().fill(slot.info != nil && slot.reason == nil ? Color.mint : Color.white.opacity(0.8))
                        .frame(width: 6, height: 6)
                    Text(slot.info == nil && !slot.loading ? "内置预览" : slot.status)
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(.black.opacity(0.35), in: .capsule)
                Spacer()
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(slot.info == nil ? Source.sample.label : slot.assignment?.source.label ?? "")
                            .font(.system(size: number == nil ? 20 : 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(metadata).foregroundStyle(.white.opacity(0.83)).font(.system(size: 12)).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    if slot.loading {
                        ProgressView().controlSize(.small)
                    } else {
                        let paused = allPaused || slot.assignment?.paused == true
                        let title = slot.info == nil ? "使用内置壁纸" : (paused ? "继续播放" : "暂停此屏")
                        Button {
                            if slot.info == nil { slot.select(.sample) }
                            else {
                                if allPaused { resumeAll() }
                                slot.setPaused(!paused)
                            }
                        } label: {
                            Image(systemName: slot.info == nil || paused ? "play.fill" : "pause.fill")
                                .font(.system(size: 16)).frame(width: 40, height: 40)
                                .background(.white.opacity(0.22), in: .circle).contentShape(.circle)
                        }.buttonStyle(.plain).help(title).accessibilityLabel(title).disabled(busy)
                    }
                }
            }.foregroundStyle(.white).padding(19)
        }
        .clipShape(.rect(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(accent, lineWidth: targeted ? 4 : 0))
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, let url = urls.first, url.isFileURL else { return false }
            slot.select(.file(url))
            return true
        } isTargeted: { targeted = $0 }
    }

    private var metadata: String {
        guard let info = slot.info else { return "1920 × 1080    ·    24 fps    ·    静音循环" }
        return "\(Int(info.size.width)) × \(Int(info.size.height))    ·    \(info.fps.formatted(.number.precision(.fractionLength(0...2)))) fps    ·    \(info.codecName)"
    }

    private var economy: some View {
        HStack(spacing: 13) {
            Image(systemName: "leaf.fill").font(.system(size: 17)).foregroundStyle(accent)
                .frame(width: 37, height: 37).background(accent.opacity(0.12), in: .circle)
            VStack(alignment: .leading, spacing: 5) {
                Text("节能副本").font(.body.weight(.medium))
                if let progress = slot.progress {
                    ProgressView(value: progress).progressViewStyle(.linear)
                } else {
                    Text(economyDescription).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if let progress = slot.progress {
                Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                Button("取消") { slot.cancel() }
            } else if slot.info?.needsProxy == true || slot.assignment?.proxy != nil {
                Toggle("节能副本", isOn: Binding(get: { slot.assignment?.useProxy ?? false }, set: { slot.useEconomy($0) }))
                    .toggleStyle(.switch).labelsHidden().disabled(busy)
            }
        }.frame(minHeight: 58)
    }

    private var economyDescription: String {
        if slot.assignment?.useProxy == true { return "正在播放本地副本。关闭后切回原片。" }
        if slot.assignment?.proxy != nil { return "已生成副本，可随时切换，无需重新转换。" }
        if slot.info?.needsProxy == false { return "当前视频已适合低负载播放，无需转换。" }
        if slot.info == nil { return "选择高分辨率或高帧率视频后，可生成节能副本。" }
        return "一次转换为最高 1080p、24 fps 的 HEVC 视频，保留原片。"
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "设为壁纸"
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            if result == .OK, let url = picker.url { slot.select(.file(url)) }
        }
    }
}
