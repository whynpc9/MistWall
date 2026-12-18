import AppKit
import KubaiIcons
import SwiftUI
import UniformTypeIdentifiers
import WallpaperCore

private func formatByteCount(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
}

struct ControlPanel: View {
    static func size(multiple: Bool) -> CGSize {
        multiple ? CGSize(width: 1004, height: 576) : CGSize(width: 872, height: 548)
    }
    private var multiple: Bool { model.slots.count > 1 }
    let onModeChange: (Bool) -> Void
    let model: WallController

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, multiple: multiple).frame(width: multiple ? 252 : 236)
            Divider()
            VStack(spacing: 0) {
                if multiple {
                    ArrangementView(model: model)
                        .id(model.slots.map(\.id))
                        .padding(.horizontal, 24).padding(.top, 20)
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
        .tint(Theme.accent)
        .frame(width: Self.size(multiple: multiple).width, height: Self.size(multiple: multiple).height)
        .onChange(of: multiple) { _, now in onModeChange(now) }
    }
}

// MARK: - Sidebar

/// Navigation only: branding, the display list, and the few controls that act on every display.
/// Everything configurable lives behind the settings popover so the list stays readable.
private struct Sidebar: View {
    let model: WallController
    let multiple: Bool
    @State private var showingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            GroupCaption(multiple ? "显示器 · \(model.slots.count)" : "显示器")
                .padding(.leading, 20).padding(.bottom, 7)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(Array(model.slots.enumerated()), id: \.element.id) { index, slot in
                        row(for: slot, index: index)
                    }
                }.padding(.horizontal, 12)
            }
            Spacer(minLength: 10)
            footer
        }
        .background(.regularMaterial)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 1) {
                Text("岚映").font(.system(size: 18, weight: .semibold))
                Text("MistWall").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }.padding(.leading, 17).padding(.top, 34).padding(.bottom, 20)
    }

    private func row(for slot: DisplaySlot, index: Int) -> some View {
        let active = slot.id == model.selected?.id
        return Button { model.selection = slot.id } label: {
            HStack(spacing: 10) {
                PanelIcon(name: slot.monitor.builtIn ? .laptop : .monitor, size: 20,
                          color: active ? Theme.accent : .secondary, isActive: active)
                    .frame(width: 25)
                VStack(alignment: .leading, spacing: 2) {
                    Text((multiple ? "\(index + 1) · " : "") + slot.monitor.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if multiple {
                        Text(subtitle(for: slot))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    let size = slot.monitor.pixels
                    Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                        .font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                statusDot(for: slot)
            }
            .padding(.horizontal, 10).frame(height: multiple ? 64 : 48).contentShape(.rect)
            .background(active ? Theme.accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help("\(slot.monitor.name) · \((slot.activeSource ?? slot.assignment?.source)?.label ?? "系统壁纸") · \(slot.status)")
    }

    private func subtitle(for slot: DisplaySlot) -> String {
        let base = (slot.activeSource ?? slot.assignment?.source)?.label ?? "系统壁纸"
        let hasDark = slot.assignment?.darkSource != nil ? " 🌙" : ""
        let rule = model.rotationRule(for: slot)
        return (rule.isActive ? "⟳ \(base)" : base) + hasDark
    }

    @ViewBuilder private func statusDot(for slot: DisplaySlot) -> some View {
        if slot.missingReason != nil || slot.usingOfflineProxyFallback {
            Circle().fill(Theme.caution).frame(width: 7, height: 7).help(slot.status)
        } else if slot.info != nil {
            Circle().fill(slot.reason == nil ? Theme.accent : Color.secondary)
                .frame(width: 6, height: 6).help(slot.status)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.fileError {
                Text(error).font(.caption).foregroundStyle(Theme.alert)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 7) {
                let globallyPaused = model.isEffectivelyAllPaused
                Button { model.setAllPaused(!globallyPaused) } label: {
                    PanelLabel(title: globallyPaused ? "继续全部" : "暂停全部",
                               icon: globallyPaused ? .play : .pause)
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large).disabled(!model.assigned && !globallyPaused)
                Button { showingSettings = true } label: {
                    PanelIcon(name: .sliders, isActive: showingSettings)
                }
                .controlSize(.large).help("播放、省电与系统集成设置")
                .popover(isPresented: $showingSettings, arrowEdge: .trailing) {
                    SettingsPopover(model: model)
                }
                Button { NSApp.terminate(nil) } label: { PanelIcon(name: .power) }
                    .controlSize(.large).help("退出岚映并恢复系统壁纸")
            }.tint(.primary)
        }
        .padding(.horizontal, 17).padding(.bottom, 17)
    }
}

// MARK: - Settings

/// Every persisted preference, grouped by what it affects. Kept out of the sidebar on purpose.
private struct SettingsPopover: View {
    let model: WallController
    private var multiple: Bool { model.slots.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("设置").font(.system(size: 14, weight: .semibold))
            playbackGroup
            powerGroup
            systemGroup
            economyGroup
        }
        .padding(17)
        .frame(width: 352)
    }

    private var playbackGroup: some View {
        group("播放") {
            switchRow("切换时平滑淡入淡出", \.crossfade)
            if multiple {
                Divider()
                HStack {
                    Text("多屏模式").font(.system(size: 12))
                    Spacer()
                    Picker("", selection: Binding(get: { model.settings.syncMode },
                                                  set: { model.setSyncMode($0) })) {
                        ForEach(MultiScreenSyncMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().controlSize(.small).fixedSize()
                }
                footnote(model.settings.syncMode.helpText)
            }
        }
    }

    private var powerGroup: some View {
        group("省电暂停") {
            switchRow("被窗口遮挡时暂停", \.pauseWhenCovered)
                .help("全屏或最大化窗口遮挡桌面时自动暂停，并延迟释放解码缓存")
            switchRow("调度中心时恢复播放", \.playInMissionControl)
                .disabled(!model.settings.pauseWhenCovered)
            footnote("开启会唤醒解码器、略增切窗能耗与轮询，原生全屏背景除外")
            Divider()
            switchRow("使用电池时暂停", \.pauseOnBattery)
            switchRow("低电量模式时暂停", \.pauseOnLowPower)
        }
    }

    private var systemGroup: some View {
        group("系统集成") {
            SwitchRow(isOn: Binding(get: { model.settings.syncStaticFrame },
                                    set: { model.setStaticFrameSync($0) })) {
                Text("同步静帧到调度中心")
            }
            .help("开启后会修改系统静态壁纸以对齐调度中心缩略图（非动态锁屏）；关闭开关即还原备份的原系统壁纸")
            Divider()
            SwitchRow(isOn: Binding(get: { model.diagnosticsVisible },
                                    set: { model.diagnosticsVisible = $0 })) {
                Text("显示屏幕诊断浮层")
            }
            .help("在各显示器左上角实时显示分辨率、播放源、帧率与休眠状态")
        }
    }

    /// The only place the proxy cache is reported, now that the sidebar no longer carries it.
    private var economyGroup: some View {
        group("节能副本") {
            HStack {
                Text(model.copiesBytes > 0
                     ? "缓存已占用 \(formatByteCount(model.copiesBytes))"
                     : "尚未生成副本")
                    .font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(model.copiesBytes > 0 ? .primary : .secondary)
                Spacer()
                if model.hasRemovableOfflineCopies {
                    Button("清理离线屏") { model.removeOfflineScreenCopies() }
                        .controlSize(.small)
                        .help("删除已断开显示器的节能副本文件，保留其原片分配记录")
                }
            }
            if multiple {
                let candidates = model.economyCandidates().count
                let toOriginal = model.switchable(toEconomy: false).count
                if candidates > 0 || toOriginal > 0 { Divider() }
                if candidates > 0 {
                    Button("全部启用节能副本（\(candidates) 屏）") { model.enableEconomyForAll() }
                        .controlSize(.small)
                        .help("按顺序为高负载屏幕生成并启用节能副本，同源自动复用")
                }
                if toOriginal > 0 {
                    Button("全部切回原片（\(toOriginal) 屏）") { model.switchCachedMovies(toEconomy: false) }
                        .controlSize(.small)
                }
            }
        }
    }

    private func switchRow(_ title: String, _ key: WritableKeyPath<Settings, Bool>) -> some View {
        SwitchRow(isOn: Binding(get: { model.settings[keyPath: key] },
                                set: { model.set(key, $0) })) {
            Text(title)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            GroupCaption(title)
            Card(inset: 12) {
                VStack(alignment: .leading, spacing: 9, content: content)
            }
        }
    }
}

// MARK: - Detail pane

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
    /// Multi-display mode puts the artwork and the source block side by side.
    private var sideBySide: Bool { number != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if sideBySide {
                HStack(alignment: .top, spacing: 16) {
                    artwork.frame(width: 378, height: 213)
                    playbackCard.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                artwork.frame(height: 296)
                playbackCard
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sideBySide ? 24 : 26)
        .padding(.top, sideBySide ? 14 : 22)
        .padding(.bottom, 18)
        .task(id: preview) {
            poster = nil
            let next = try? await Movie.poster(url: preview)
            if !Task.isCancelled { poster = next }
        }
        .alert("未能应用壁纸", isPresented: Binding(get: { slot.error != nil }, set: { if !$0 { slot.error = nil } })) {
            Button("好", role: .cancel) { slot.error = nil }
        } message: { Text(slot.error ?? "") }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            if let number {
                Text("\(number)").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(Theme.accent, in: .circle)
                Text(slot.monitor.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                if slot.monitor.isMain {
                    Text("主显示器").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.cardFill, in: .capsule)
                }
            } else {
                Text("动态壁纸").font(.system(size: 20, weight: .semibold))
            }
            Spacer(minLength: 8)
            if slot.assignment != nil { favoriteButton }
            if model.canAdvanceNext(for: slot) {
                Button { model.advanceWallpaper(for: slot) } label: {
                    PanelIcon(name: .skipForward, size: 14)
                }
                .controlSize(.small).disabled(busy).help("切换到下一张壁纸")
            }
            moreMenu
        }.frame(height: 24)
    }

    private var favoriteButton: some View {
        let fav = model.settings.isFavorite(slot.activeSource ?? slot.assignment?.source)
        return Button { model.toggleFavorite(for: slot) } label: {
            PanelIcon(name: .star, size: 15, color: fav ? Theme.caution : .secondary, isActive: fav)
                .frame(width: 22, height: 22).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(fav ? "取消收藏此壁纸" : "收藏此壁纸（可用于收藏轮播）")
    }

    /// Everything that is occasional: rotation, the dark-appearance pair, relocation and reset.
    private var moreMenu: some View {
        Menu {
            Section("自动轮播") { rotationItems }
            if slot.assignment != nil {
                Section("深色外观") { darkAppearanceItems }
            }
            if slot.missingReason != nil || slot.usingOfflineProxyFallback {
                Divider()
                Button("重新定位原片…") { relocate() }
            }
            if slot.assignment != nil {
                Divider()
                if slot.activeProxyID != nil && !slot.usingOfflineProxyFallback {
                    Button("删除节能副本", role: .destructive) { slot.removeEconomyCopy() }
                }
                Button("恢复系统壁纸", role: .destructive) { slot.clear() }
            }
        } label: {
            // A Menu on macOS only renders Text/Label content, so its own label stays an SF Symbol.
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .controlSize(.small)
        .fixedSize()
        .disabled(busy)
        .help("轮播、深色外观与重置")
    }

    // MARK: Source & economy

    /// One card for everything this display plays: which file, how it is framed, and whether it
    /// runs from an economy proxy. All of it is per-display state, so it belongs together, and
    /// each line is the same icon/label/control row the sidebar and settings popover use.
    private var playbackCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 11) {
                sourceRow
                if slot.info != nil { sizingRow }
                Divider().padding(.vertical, 1)
                economyRow
            }
        }
    }

    private var sourceRow: some View {
        PanelRow(icon: .film, title: "壁纸来源",
                 detail: sourceDetail,
                 detailColor: slot.missingReason != nil ? Theme.caution : .secondary,
                 iconColor: slot.missingReason != nil ? Theme.caution : .secondary) {
            if slot.assignment == nil {
                Button { choose() } label: {
                    PanelLabel(title: "选择视频…", icon: .folderOpen, size: 14, color: .white)
                }
                .buttonStyle(.borderedProminent).controlSize(.small).disabled(busy)
            } else {
                sourceMenu
            }
        }
    }

    /// The rotation rule, or why the original is unreachable: whichever the display is doing now.
    private var sourceDetail: String? {
        if let missing = slot.missingReason {
            return slot.usingOfflineProxyFallback
                ? "\(missing.label) · 暂播本地副本"
                : "\(missing.label) · 插回磁盘自动恢复"
        }
        guard rule.isActive else { return nil }
        let pool = model.playlistPool(for: slot).count
        let where_ = rule.mode == .folder ? (rule.folderURL?.lastPathComponent ?? "文件夹") : "收藏"
        let order = rule.shuffle ? "随机" : "顺序"
        let timing = rule.intervalMinutes == 0 ? "唤醒时切" : "每 \(rule.intervalMinutes) 分钟"
        return "轮播 \(where_) · \(pool) 支 · \(order) · \(timing)"
    }

    /// Picking a file, the built-in clip and the catalog are one menu: three buttons' worth of
    /// chrome for an action taken once per display.
    private var sourceMenu: some View {
        let favs = model.favoriteEntries
        let recents = model.recentEntries
        return Menu {
            Button("选择视频…") { choose() }
            if slot.assignment?.source != .sample {
                Button("使用内置壁纸") { model.selectSource(.sample, on: slot) }
            }
            if !favs.isEmpty {
                Section("收藏壁纸") {
                    ForEach(favs) { entry in
                        Button { model.applyCatalogEntry(entry, to: slot) } label: {
                            Label(entry.source.label, systemImage: "star.fill")
                        }
                    }
                }
            }
            if !recents.isEmpty {
                Section("最近使用") {
                    ForEach(recents.prefix(10)) { entry in
                        Button(entry.source.label) { model.applyCatalogEntry(entry, to: slot) }
                    }
                }
            }
            if !favs.isEmpty || !recents.isEmpty {
                Divider()
                Menu("管理记录") {
                    ForEach(favs + recents.prefix(10)) { entry in
                        Button("移除「\(entry.source.label)」", role: .destructive) {
                            model.removeCatalogEntry(entry)
                        }
                    }
                }
            }
        } label: {
            Label("更换", systemImage: "rectangle.stack")
        }
        .controlSize(.small).fixedSize().disabled(busy)
        .help("选择本地视频，或从收藏与最近使用中切换")
    }

    private var sizingRow: some View {
        PanelRow(icon: .ratio, title: "画面比例") {
            sizingPicker.frame(width: 168)
        }
    }

    private var sizingPicker: some View {
        Picker("画面比例", selection: Binding(get: { slot.assignment?.sizing ?? .fill },
                                            set: { slot.setSizing($0) })) {
            ForEach(Sizing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.small).disabled(busy)
    }

    // MARK: Artwork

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
            LinearGradient(colors: [.black.opacity(0.25), .clear, .black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    statusChip
                    Spacer(minLength: 8)
                    if let gradeInfo = slot.sourceInfo ?? slot.info { gradeBadge(for: gradeInfo) }
                }
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text((slot.activeSource ?? slot.assignment?.source)?.label ?? Source.sample.label)
                            .font(.system(size: sideBySide ? 15 : 19, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Text(metadata).foregroundStyle(.white.opacity(0.82))
                            .font(.system(size: 11)).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    transportButton
                }
            }.foregroundStyle(.white).padding(sideBySide ? 15 : 18)
        }
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(Theme.accent, lineWidth: targeted ? 3 : 0))
        .dropDestination(for: URL.self) { urls, _ in receiveDrop(urls) } isTargeted: { targeted = $0 }
    }

    private var statusChip: some View {
        HStack(spacing: 6) {
            Circle().fill(statusIndicatorColor).frame(width: 6, height: 6)
            Text(slot.info == nil && slot.missingReason == nil && !slot.loading ? "内置预览" : slot.status)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.black.opacity(0.42), in: .capsule)
    }

    @ViewBuilder private var transportButton: some View {
        if slot.loading {
            ProgressView().controlSize(.small)
        } else if slot.missingReason != nil && slot.info == nil {
            Button { relocate() } label: {
                PanelIcon(name: .folderSearch, size: 17, color: .black.opacity(0.78))
                    .frame(width: 38, height: 38)
                    .background(Theme.OnMedia.caution.opacity(0.85), in: .circle)
                    .contentShape(.circle)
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
                PanelIcon(name: slot.info == nil || paused ? .play : .pause, size: 17, color: .white)
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.22), in: .circle).contentShape(.circle)
            }.buttonStyle(.plain).help(title).accessibilityLabel(title).disabled(busy)
        }
    }

    @ViewBuilder private func gradeBadge(for info: MovieInfo) -> some View {
        let color: Color = switch info.grade {
        case .direct: Theme.OnMedia.accent
        case .recommendProxy: Theme.OnMedia.caution
        case .softwareWarning: Theme.OnMedia.alert
        }
        Text(info.isHDR ? "\(info.grade.rawValue) · HDR" : info.grade.rawValue)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.42), in: .capsule)
    }

    private var statusIndicatorColor: Color {
        if slot.missingReason != nil || slot.usingOfflineProxyFallback { return Theme.OnMedia.caution }
        if slot.info != nil && slot.reason == nil { return Theme.OnMedia.accent }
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

    private func receiveDrop(_ urls: [URL]) -> Bool {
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
    }

    /// True once this display's clip is heavy enough to be worth a proxy, or already has one.
    private var offersEconomySwitch: Bool {
        guard let assignment = slot.assignment else { return false }
        return (slot.sourceInfo ?? slot.info)?.needsProxy(for: assignment.preset) == true
            || slot.activeProxyID != nil
    }

    private var economyRow: some View {
        let on = slot.assignment?.useProxy == true
        return PanelRow(icon: .gauge, title: "节能副本",
                        detail: economyStatus, progress: slot.progress,
                        iconColor: on ? Theme.accent : .secondary, iconActive: on) {
            HStack(spacing: 7) {
                economyPreset
                economyTrailing
            }
        }
        .help(economyDetail)
    }

    @ViewBuilder private var economyPreset: some View {
        if let assignment = slot.assignment, offersEconomySwitch, slot.progress == nil {
            Picker("档位", selection: Binding(get: { assignment.preset },
                                            set: { slot.setEconomyPreset($0) })) {
                ForEach(EconomyPreset.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().controlSize(.small).frame(width: 96)
            .disabled(busy || slot.usingOfflineProxyFallback)
            .help(assignment.preset.summary)
        }
    }

    @ViewBuilder private var economyTrailing: some View {
        if slot.progress != nil {
            Button { slot.cancel() } label: { PanelIcon(name: .x, size: 13, color: .secondary) }
                .buttonStyle(.plain).help("取消生成副本")
        } else if let assignment = slot.assignment, offersEconomySwitch {
            Toggle("节能副本", isOn: Binding(get: { assignment.useProxy },
                                          set: { slot.useEconomy($0) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .disabled(busy || slot.usingOfflineProxyFallback)
        }
    }

    private static func specs(_ size: CGSize, _ fps: Double) -> String {
        "\(Int(size.width))×\(Int(size.height)) · \(Int(fps.rounded()))fps"
    }

    /// Deliberately terse and parallel across states, so the row reads as a status, not a
    /// paragraph. `economyDetail` carries the full comparison in the tooltip.
    private var economyStatus: String {
        guard let assignment = slot.assignment else { return "选择视频后可按需生成" }
        if let progress = slot.progress {
            return "正在生成副本 \(Int((progress * 100).rounded()))%"
        }
        if slot.usingOfflineProxyFallback, let current = slot.info {
            return "原片离线 · 暂播副本 \(Self.specs(current.size, Double(current.fps)))"
        }
        if assignment.useProxy, let current = slot.info {
            let copySize = slot.proxyFileBytes ?? current.fileSize
            if let orig = slot.sourceInfo, orig.fileSize > 0, copySize > 0 {
                let saved = max(0, Int(((1.0 - Double(copySize) / Double(orig.fileSize)) * 100).rounded()))
                return "\(Self.specs(current.size, Double(current.fps))) · 省 \(saved)%"
            }
            return "播放中 · \(Self.specs(current.size, Double(current.fps)))"
        }
        if slot.activeProxyID != nil, let bytes = slot.proxyFileBytes {
            return "副本就绪 \(formatByteCount(bytes)) · 可秒切"
        }
        if let orig = slot.sourceInfo {
            guard orig.needsProxy(for: assignment.preset) else { return "原片已可低开销直放" }
            let est = orig.estimateProxy(for: assignment.preset)
            return "预计 \(Self.specs(est.size, est.fps)) · 约 \(formatByteCount(est.estimatedBytes))"
        }
        return "可生成无 B 帧 HEVC 副本"
    }

    /// The full before/after comparison, shown on hover rather than spelled out in the row.
    private var economyDetail: String {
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

    // MARK: Rotation & dark appearance menu items

    @ViewBuilder private var rotationItems: some View {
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
            Menu("轮播选项") {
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
            }
        }
    }

    @ViewBuilder private var darkAppearanceItems: some View {
        let darkSource = slot.assignment?.darkSource
        if let darkSource {
            Text("当前：\(darkSource.label)")
            Button("更换深色视频…") { chooseDarkVideo() }
            Button("移除深色绑定（全天同片）", role: .destructive) { slot.setDarkSource(nil) }
        } else {
            Button("选择深色外观视频…") { chooseDarkVideo() }
        }
        let candidates = model.favoriteEntries + model.recentEntries.prefix(6)
        if !candidates.isEmpty {
            Menu("从媒体库选用") {
                ForEach(candidates) { entry in
                    Button(entry.source.label) { slot.setDarkSource(entry.source) }
                }
            }
        }
    }

    // MARK: File pickers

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
