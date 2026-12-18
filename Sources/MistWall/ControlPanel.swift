import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WallpaperCore

let accent = Color(red: 0.09, green: 0.51, blue: 0.53)

private func formatByteCount(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
}

struct ControlPanel: View {
    static func size(multiple: Bool) -> CGSize {
        multiple ? CGSize(width: 976, height: 742) : CGSize(width: 816, height: 612)
    }
    private var multiple: Bool { model.slots.count > 1 }
    let onModeChange: (Bool) -> Void
    let model: WallController

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: multiple ? 248 : 232).background(.regularMaterial)
            Divider()
            VStack(spacing: 0) {
                if multiple {
                    ArrangementView(model: model)
                        .id(model.slots.map(\.id))
                        .padding(.horizontal, 26).padding(.top, 22)
                }
                if let slot = model.selected {
                    DetailView(model: model, slot: slot,
                               number: multiple ? model.number(of: slot) : nil)
                        .id(slot.id)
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
                    .resizable().frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text("岚映").font(.system(size: 21, weight: .semibold))
                    Text("MistWall").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }.padding(.leading, 16).padding(.top, 36).padding(.bottom, 18)
            Text(multiple ? "显示器  ·  \(model.slots.count)" : "显示器")
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 23)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(model.slots.enumerated()), id: \.element.id) { index, slot in
                        let active = slot.id == model.selected?.id
                        Button { model.selection = slot.id } label: {
                            HStack(spacing: 11) {
                                Image(systemName: slot.monitor.builtIn ? "laptopcomputer" : "display")
                                    .font(.system(size: 21)).frame(width: 28)
                                    .foregroundStyle(active ? accent : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((model.slots.count > 1 ? "\(index+1) · " : "") + slot.monitor.name)
                                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    if multiple {
                                        Text(slotSubtitle(for: slot))
                                            .font(.callout).lineLimit(1).truncationMode(.middle)
                                            .foregroundStyle(.secondary)
                                    }
                                    let size = slot.monitor.pixels
                                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                                        .foregroundStyle(.secondary).font(.caption).monospacedDigit()
                                }
                                Spacer(minLength: 0)
                                statusDot(for: slot)
                            }
                            .padding(.horizontal, 11).frame(height: multiple ? 68 : 49).contentShape(.rect)
                            .background(active ? accent.opacity(0.14) : .clear, in: .rect(cornerRadius: 11))
                        }.buttonStyle(.plain)
                            .help("\(slot.monitor.name) · \((slot.activeSource ?? slot.assignment?.source)?.label ?? "系统壁纸") · \(slot.status)")
                    }
                }.padding(.horizontal, 12)
            }.padding(.top, 8)
            if let error = model.fileError {
                Text(error).font(.caption).foregroundStyle(.red).padding(.horizontal, 18)
            }
            VStack(spacing: 9) {
                if model.copiesBytes > 0 {
                    HStack(spacing: 6) {
                        Text("副本缓存 \(formatByteCount(model.copiesBytes))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        Spacer()
                        if model.hasRemovableOfflineCopies {
                            Button("清理离线屏") { model.removeOfflineScreenCopies() }
                                .buttonStyle(.plain).font(.caption).foregroundStyle(accent)
                                .help("删除已断开显示器的节能副本文件，保留其原片分配记录")
                        }
                    }
                }
                if multiple {
                    Menu {
                        ForEach(MultiScreenSyncMode.allCases, id: \.self) { mode in
                            Button {
                                model.setSyncMode(mode)
                            } label: {
                                HStack {
                                    Text("\(mode.rawValue) — \(mode.helpText)")
                                    if model.settings.syncMode == mode {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("多屏模式：\(model.settings.syncMode.rawValue)", systemImage: "rectangle.connected.to.line.below")
                    }
                    .tint(.primary)
                    .help(model.settings.syncMode.helpText)
                }
                if multiple && (model.slots.contains(where: { $0.activeProxyID != nil }) || !model.economyCandidates().isEmpty || !model.switchable(toEconomy: false).isEmpty) {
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
                    .tint(.primary).help("批量切换或按顺序为高负载屏幕生成并启用节能副本（同源自动复用）")
                }
                if !multiple {
                    Button {
                        model.diagnosticsVisible.toggle()
                    } label: {
                        Label(model.diagnosticsVisible ? "关闭屏幕诊断浮层" : "显示屏幕诊断浮层",
                              systemImage: model.diagnosticsVisible ? "waveform.badge.xmark" : "waveform")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                policy("切换时平滑淡入淡出", \.crossfade)
                policy("被窗口遮挡时暂停", \.pauseWhenCovered)
                    .help("全屏或最大化窗口遮挡桌面时自动暂停，并延迟释放解码缓存")
                VStack(alignment: .leading, spacing: 2) {
                    policy("调度中心时恢复播放", \.playInMissionControl)
                        .disabled(!model.settings.pauseWhenCovered)
                    Text("开启会唤醒解码器、略增切窗能耗与轮询，原生全屏背景除外")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .help("默认关闭。开启后在普通桌面空间进入 Mission Control 时会放行遮挡暂停并恢复播放：可能重新拉起视频解码器（高频切窗会削弱休眠省电收益、存在约 0.5–1.5 秒响应延迟），原生全屏 App 空间背后的系统壁纸不适用。")
                policy("使用电池时暂停", \.pauseOnBattery)
                policy("低电量模式时暂停", \.pauseOnLowPower)
                Toggle("同步静帧到调度中心", isOn: Binding(
                    get: { model.settings.syncStaticFrame },
                    set: { model.setStaticFrameSync($0) }
                ))
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("开启后会修改系统静态壁纸以对齐调度中心缩略图（非动态锁屏）；关闭开关即还原备份的原系统壁纸")
                Divider()
                HStack {
                    let globallyPaused = model.isEffectivelyAllPaused
                    Button { model.setAllPaused(!globallyPaused) } label: {
                        Label(globallyPaused ? "继续全部" : "暂停全部",
                              systemImage: globallyPaused ? "play.fill" : "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large).disabled(!model.assigned && !globallyPaused)
                    Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                        .help("退出岚映并恢复系统壁纸").controlSize(.large)
                }.tint(.primary)
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
        }
    }

    private func slotSubtitle(for slot: DisplaySlot) -> String {
        let base = (slot.activeSource ?? slot.assignment?.source)?.label ?? "系统壁纸"
        let hasDark = slot.assignment?.darkSource != nil ? " 🌙" : ""
        let rule = model.rotationRule(for: slot)
        return (rule.isActive ? "⟳ \(base)" : base) + hasDark
    }

    @ViewBuilder private func statusDot(for slot: DisplaySlot) -> some View {
        if slot.missingReason != nil || slot.usingOfflineProxyFallback {
            Circle().fill(Color.orange).frame(width: 7, height: 7).help(slot.status)
        } else if slot.info != nil {
            Circle().fill(slot.reason == nil ? accent : Color.secondary)
                .frame(width: 6, height: 6).help(slot.status)
        }
    }

    private func policy(_ label: String, _ key: WritableKeyPath<Settings, Bool>) -> some View {
        Toggle(label, isOn: Binding(get: { model.settings[keyPath: key] }, set: { model.set(key, $0) }))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DetailView: View {
    let model: WallController
    let slot: DisplaySlot
    let number: Int?
    @State private var poster: CGImage?
    @State private var targeted = false

    private var allPaused: Bool { model.isEffectivelyAllPaused }
    private var busy: Bool { slot.loading || slot.progress != nil }
    private var preview: URL { slot.currentURL ?? Source.sample.url }
    private var rule: RotationRule { model.rotationRule(for: slot) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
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
                if let gradeInfo = slot.sourceInfo ?? slot.info {
                    gradeBadge(for: gradeInfo)
                }
                Spacer()
                if slot.assignment != nil {
                    let fav = model.settings.isFavorite(slot.activeSource ?? slot.assignment?.source)
                    Button {
                        model.toggleFavorite(for: slot)
                    } label: {
                        Image(systemName: fav ? "star.fill" : "star")
                            .foregroundStyle(fav ? .yellow : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(fav ? "取消收藏此壁纸" : "收藏此壁纸（可用于收藏轮播）")
                    darkAppearanceMenu
                }
                catalogMenu
                rotationMenu
                if model.canAdvanceNext(for: slot) {
                    Button {
                        model.advanceWallpaper(for: slot)
                    } label: {
                        Image(systemName: "forward.end.fill")
                    }
                    .controlSize(.small)
                    .disabled(busy)
                    .help("切换到下一张壁纸")
                }
                if slot.missingReason != nil || slot.usingOfflineProxyFallback {
                    Button("重新定位…") { relocate() }
                        .controlSize(.small)
                        .tint(.orange)
                }
                if slot.assignment != nil {
                    Button("恢复系统壁纸") { slot.clear() }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }.frame(height: 32).padding(.bottom, 12)

            if number != nil {
                HStack(spacing: 24) {
                    artwork.frame(width: 368, height: 205)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("视频来源").foregroundStyle(.secondary).font(.callout)
                        chooseButton
                        sampleButton
                        if rule.isActive {
                            rotationSummaryBadge
                        }
                        if let missing = slot.missingReason {
                            missingNotice(missing)
                        }
                        Spacer(minLength: 4)
                        if slot.info != nil {
                            Text("画面比例").foregroundStyle(.secondary).font(.callout)
                            sizingPicker
                        } else if slot.missingReason == nil {
                            Text("也可以把视频拖到左侧预览").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 205).padding(.bottom, 16)
            } else {
                artwork.frame(height: 252)
                if rule.isActive {
                    rotationSummaryBadge.padding(.top, 8)
                }
                if let missing = slot.missingReason {
                    missingNotice(missing).padding(.top, 8)
                }
                HStack {
                    chooseButton
                    sampleButton
                    Spacer()
                    if slot.info != nil { sizingPicker.frame(width: 173) }
                    else { Text("也可拖入本地视频").foregroundStyle(.secondary).font(.callout) }
                }.padding(.vertical, 13)
            }
            Divider()
            Spacer(minLength: 6)
            economy
            Spacer(minLength: 5)
        }
        .padding(.horizontal, number == nil ? 28 : 26)
        .padding(.top, number == nil ? 22 : 15).padding(.bottom, 10)
        .task(id: preview) {
            poster = nil
            let next = try? await Movie.poster(url: preview)
            if !Task.isCancelled { poster = next }
        }
        .alert("未能应用壁纸", isPresented: Binding(get: { slot.error != nil }, set: { if !$0 { slot.error = nil } })) {
            Button("好", role: .cancel) { slot.error = nil }
        } message: { Text(slot.error ?? "") }
    }

    @ViewBuilder private var darkAppearanceMenu: some View {
        let darkSource = slot.assignment?.darkSource
        Menu {
            if let darkSource {
                Section("深色外观视频：\(darkSource.label)") {
                    Button("更换深色视频…") { chooseDarkVideo() }
                    Button("移除深色绑定（全天同片）", role: .destructive) {
                        slot.setDarkSource(nil)
                    }
                }
            } else {
                Button("选择深色外观视频…") { chooseDarkVideo() }
            }
            let candidates = model.favoriteEntries + model.recentEntries.prefix(6)
            if !candidates.isEmpty {
                Section("从媒体库选用深色视频") {
                    ForEach(candidates) { entry in
                        Button(entry.source.label) {
                            slot.setDarkSource(entry.source)
                        }
                    }
                }
            }
        } label: {
            Label(darkSource != nil ? "深色" : "明暗", systemImage: darkSource != nil ? "moon.stars.fill" : "moon.stars")
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(busy)
        .help(darkSource.map { "已绑定深色外观视频：\($0.label)（随系统浅色/深色自动切换）" } ?? "可选为深色模式绑定另一支壁纸视频")
    }

    @ViewBuilder private var catalogMenu: some View {
        let favs = model.favoriteEntries
        let recents = model.recentEntries
        if !favs.isEmpty || !recents.isEmpty {
            Menu {
                if !favs.isEmpty {
                    Section("收藏壁纸") {
                        ForEach(favs) { entry in
                            Button {
                                model.applyCatalogEntry(entry, to: slot)
                            } label: {
                                Label(entry.source.label, systemImage: "star.fill")
                            }
                        }
                    }
                }
                if !recents.isEmpty {
                    Section("最近使用") {
                        ForEach(recents.prefix(10)) { entry in
                            Button {
                                model.applyCatalogEntry(entry, to: slot)
                            } label: {
                                Text(entry.source.label)
                            }
                        }
                    }
                }
                Divider()
                Menu("管理记录") {
                    ForEach(favs + recents.prefix(10)) { entry in
                        Button("移除「\(entry.source.label)」", role: .destructive) {
                            model.removeCatalogEntry(entry)
                        }
                    }
                }
            } label: {
                Label("媒体库", systemImage: "sparkles.rectangle.stack")
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(busy)
            .help("从收藏或最近使用的本地视频快速切换")
        }
    }

    private var rotationMenu: some View {
        Menu {
            Button {
                model.setRotationRule(RotationRule(mode: .off), for: slot)
            } label: {
                if rule.mode == .off { Label("单支循环", systemImage: "checkmark") }
                else { Text("单支循环") }
            }

            let favCount = model.favoriteEntries.count
            Button {
                var next = rule
                next.mode = .favorites
                model.setRotationRule(next, for: slot)
            } label: {
                let title = "收藏轮播（\(favCount) 项）"
                if rule.mode == .favorites { Label(title, systemImage: "checkmark") }
                else { Text(title) }
            }.disabled(favCount < 2 && rule.mode != .favorites)

            Button {
                chooseRotationFolder()
            } label: {
                let folderName = rule.folderURL.map { "文件夹：\($0.lastPathComponent)" } ?? "选择轮播文件夹…"
                if rule.mode == .folder { Label(folderName, systemImage: "checkmark") }
                else { Text(folderName) }
            }

            if rule.isActive {
                Divider()
                Button {
                    var next = rule
                    next.shuffle.toggle()
                    model.setRotationRule(next, for: slot)
                } label: {
                    if rule.shuffle { Label("随机顺序", systemImage: "checkmark") }
                    else { Text("随机顺序") }
                }

                Section("自动切换间隔") {
                    ForEach([5, 15, 30, 60, 0], id: \.self) { mins in
                        let label = mins == 0 ? "仅唤醒或手动切换" : "每 \(mins) 分钟"
                        Button {
                            var next = rule
                            next.intervalMinutes = mins
                            model.setRotationRule(next, for: slot)
                        } label: {
                            if rule.intervalMinutes == mins { Label(label, systemImage: "checkmark") }
                            else { Text(label) }
                        }
                    }
                }

                if model.canAdvanceNext(for: slot) {
                    Divider()
                    Button("立即切到下一张") {
                        model.advanceWallpaper(for: slot)
                    }
                }
            }
        } label: {
            Label(rule.isActive ? rule.mode.rawValue : "轮播", systemImage: rule.isActive ? "repeat.circle.fill" : "repeat")
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(busy)
        .help("设置此显示器的收藏或本地文件夹自动轮播")
    }

    private var rotationSummaryBadge: some View {
        let count = model.playlistPool(for: slot).count
        let order = rule.shuffle ? "随机" : "顺序"
        let timing = rule.intervalMinutes == 0 ? "唤醒/手动切" : "每 \(rule.intervalMinutes) 分钟"
        let sourceText = rule.mode == .folder
            ? "文件夹「\(rule.folderURL?.lastPathComponent ?? "未知")」"
            : "收藏列表"
        return HStack(spacing: 5) {
            Image(systemName: "repeat").font(.caption2).foregroundStyle(accent)
            Text("\(sourceText)（\(count) 支）· \(order) · \(timing)")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder private func gradeBadge(for info: MovieInfo) -> some View {
        let color: Color = switch info.grade {
        case .direct: .green
        case .recommendProxy: .teal
        case .softwareWarning: .orange
        }
        let text = info.isHDR ? "\(info.grade.rawValue) · HDR" : info.grade.rawValue
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.13), in: .capsule)
    }

    private func missingNotice(_ missing: MissingSourceReason) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "externaldrive.badge.exclamationmark").foregroundStyle(.orange)
            Text(slot.usingOfflineProxyFallback ? "\(missing.label)，正播放本地副本" : "\(missing.label)，插回磁盘将自动恢复")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private var chooseButton: some View {
        Button(action: { choose() }) {
            Label("选择视频…", systemImage: "folder").frame(minWidth: 102, maxWidth: number == nil ? nil : .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
    }

    @ViewBuilder private var sampleButton: some View {
        if (slot.info == nil && slot.missingReason == nil) || slot.assignment?.source != .sample {
            Button { model.selectSource(.sample, on: slot) } label: {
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
                    Circle().fill(statusIndicatorColor)
                        .frame(width: 6, height: 6)
                    Text(slot.info == nil && slot.missingReason == nil && !slot.loading ? "内置预览" : slot.status)
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(.black.opacity(0.35), in: .capsule)
                Spacer()
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text((slot.activeSource ?? slot.assignment?.source)?.label ?? Source.sample.label)
                            .font(.system(size: number == nil ? 20 : 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(metadata).foregroundStyle(.white.opacity(0.83)).font(.system(size: 12)).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    if slot.loading {
                        ProgressView().controlSize(.small)
                    } else if slot.missingReason != nil && slot.info == nil {
                        Button { relocate() } label: {
                            Image(systemName: "folder.badge.questionmark")
                                .font(.system(size: 16)).frame(width: 40, height: 40)
                                .background(.orange.opacity(0.75), in: .circle).contentShape(.circle)
                        }.buttonStyle(.plain).help("重新定位丢失的原片")
                    } else {
                        let paused = allPaused || slot.assignment?.paused == true
                        let title = slot.info == nil ? "使用内置壁纸" : (paused ? "继续播放" : "暂停此屏")
                        Button {
                            if slot.info == nil { model.selectSource(.sample, on: slot) }
                            else {
                                if allPaused { model.set(\.allPaused, false) }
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
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                let videos = WallpaperFolderScanner.videos(in: url)
                guard let first = videos.first else {
                    slot.error = "所选文件夹中没有找到 MP4 或 MOV 视频。"
                    return false
                }
                var nextRule = rule
                nextRule.mode = .folder
                nextRule.folderURL = url
                nextRule.folderBookmark = Source.makeBookmark(for: url)
                model.setRotationRule(nextRule, for: slot)
                model.selectSource(.file(first), on: slot)
                return true
            }
            model.selectSource(.file(url), on: slot)
            return true
        } isTargeted: { targeted = $0 }
    }

    private var statusIndicatorColor: Color {
        if slot.missingReason != nil || slot.usingOfflineProxyFallback { return .orange }
        if slot.info != nil && slot.reason == nil { return .mint }
        return .white.opacity(0.8)
    }

    private var metadata: String {
        guard let info = slot.info else {
            if let missing = slot.missingReason { return missing.label }
            return "1920 × 1080    ·    24 fps    ·    静音循环"
        }
        let sizeText = info.fileSize > 0 ? "    ·    \(formatByteCount(info.fileSize))" : ""
        return "\(Int(info.size.width)) × \(Int(info.size.height))    ·    \(info.fps.formatted(.number.precision(.fractionLength(0...2)))) fps    ·    \(info.codecName)\(sizeText)"
    }

    private var economy: some View {
        HStack(spacing: 13) {
            Image(systemName: "leaf.fill").font(.system(size: 17)).foregroundStyle(accent)
                .frame(width: 37, height: 37).background(accent.opacity(0.12), in: .circle)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("节能副本").font(.body.weight(.medium))
                    if let assignment = slot.assignment,
                       (slot.sourceInfo ?? slot.info)?.needsProxy(for: assignment.preset) == true || slot.activeProxyID != nil {
                        Picker("档位", selection: Binding(
                            get: { assignment.preset },
                            set: { slot.setEconomyPreset($0) }
                        )) {
                            ForEach(EconomyPreset.allCases, id: \.self) { preset in
                                Text(preset.rawValue).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 102)
                        .disabled(busy || slot.usingOfflineProxyFallback)
                        .help(assignment.preset.summary)
                    }
                    if slot.activeProxyID != nil && !slot.usingOfflineProxyFallback && !busy {
                        Button("删除副本") { slot.removeEconomyCopy() }
                            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                            .help("移除此副本文件并切回原片（若其他屏幕仍在共用，则仅解绑此屏）")
                    }
                }
                if let progress = slot.progress {
                    ProgressView(value: progress).progressViewStyle(.linear)
                } else {
                    Text(economyDescription).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .monospacedDigit()
                }
            }
            Spacer()
            if let progress = slot.progress {
                Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                Button("取消") { slot.cancel() }
            } else if let assignment = slot.assignment,
                      (slot.sourceInfo ?? slot.info)?.needsProxy(for: assignment.preset) == true || slot.activeProxyID != nil {
                Toggle("节能副本", isOn: Binding(get: { assignment.useProxy }, set: { slot.useEconomy($0) }))
                    .toggleStyle(.switch).labelsHidden().disabled(busy || slot.usingOfflineProxyFallback)
            }
        }.frame(minHeight: 62)
    }

    private var economyDescription: String {
        guard let assignment = slot.assignment else {
            return "选择高分辨率或高帧率视频后，可按需生成可逆切换的本地 HEVC 节能副本。"
        }
        let preset = assignment.preset
        let orig = slot.sourceInfo
        if slot.usingOfflineProxyFallback, let current = slot.info {
            let bytes = slot.proxyFileBytes.map { " · \(formatByteCount($0))" } ?? ""
            return "原片所在磁盘离线，当前暂播本地副本（\(Int(current.size.width))×\(Int(current.size.height)) · \(Int(current.fps.rounded()))fps\(bytes)）。"
        }
        if assignment.useProxy, let current = slot.info {
            let copySize = slot.proxyFileBytes ?? current.fileSize
            if let orig, orig.fileSize > 0, copySize > 0 {
                let saved = max(0, Int(((1.0 - Double(copySize) / Double(orig.fileSize)) * 100).rounded()))
                return "原片 \(Int(orig.size.width))×\(Int(orig.size.height)) · \(Int(orig.fps.rounded()))fps（\(formatByteCount(orig.fileSize))） →  副本 \(Int(current.size.width))×\(Int(current.size.height)) · \(Int(current.fps.rounded()))fps（\(formatByteCount(copySize))，省 \(saved)%）"
            }
            return "正在播放本地副本（\(Int(current.size.width))×\(Int(current.size.height)) · \(Int(current.fps.rounded()))fps）。关闭开关即切回原片。"
        }
        if slot.activeProxyID != nil, let bytes = slot.proxyFileBytes {
            return "已就绪本地副本（\(formatByteCount(bytes))），开启即可秒切，无需重新转码。"
        }
        if let orig {
            if !orig.needsProxy(for: preset) {
                return "当前原片已符合低开销直放标准（≤\(Int(preset.maxShortEdge))p · ≤\(Int(preset.maxFPS))fps 硬解），无需转换。"
            }
            let est = orig.estimateProxy(for: preset)
            return "原片 \(Int(orig.size.width))×\(Int(orig.size.height)) · \(Int(orig.fps.rounded()))fps（\(formatByteCount(orig.fileSize))） →  预计副本 \(Int(est.size.width))×\(Int(est.size.height)) · \(Int(est.fps.rounded()))fps（约 \(formatByteCount(est.estimatedBytes))）"
        }
        return "一次转换为 \(preset.summary) 的无 B 帧 HEVC 副本，随时可切回原片。"
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "设为壁纸"
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            if result == .OK, let url = picker.url { model.selectSource(.file(url), on: slot) }
        }
    }

    private func chooseRotationFolder() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.title = "选择壁纸轮播文件夹"
        picker.prompt = "用于轮播"
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            guard result == .OK, let folder = picker.url else { return }
            let videos = WallpaperFolderScanner.videos(in: folder)
            guard !videos.isEmpty else {
                slot.error = "该文件夹下未找到 MP4 或 MOV 视频。"
                return
            }
            var next = rule
            next.mode = .folder
            next.folderURL = folder
            next.folderBookmark = Source.makeBookmark(for: folder)
            model.setRotationRule(next, for: slot)
            if slot.assignment == nil || !videos.contains(where: { $0.standardizedFileURL == slot.assignment?.source.url.standardizedFileURL }) {
                model.selectSource(.file(videos[0]), on: slot)
            }
        }
    }

    private func chooseDarkVideo() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.title = "选择深色外观壁纸视频"
        picker.prompt = "绑定深色视频"
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            if result == .OK, let url = picker.url { slot.setDarkSource(.file(url)) }
        }
    }

    private func relocate() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.title = "重新定位原视频文件"
        picker.prompt = "关联此视频"
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            if result == .OK, let url = picker.url { slot.relocate(to: url) }
        }
    }
}
