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
            Sidebar(model: model, multiple: multiple).frame(width: multiple ? 264 : 258)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
                }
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
                    ContentUnavailableView(localized("No Displays Detected"), systemImage: "display")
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
            GroupCaption(multiple ? localized("Displays · \(model.slots.count)") : localized("Displays"))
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
                Text(localized("MistWall")).font(.system(size: 18, weight: .semibold))
                Text(localized("Video Wallpaper")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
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
                    HStack(spacing: 5) {
                        Text((multiple ? "\(index + 1) · " : "") + slot.monitor.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1).truncationMode(.middle)
                        if multiple && slot.monitor.isMain {
                            Text(localized("Main")).font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.supportingText)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Theme.cardStroke, in: .capsule).fixedSize()
                        }
                    }
                    if multiple {
                        Text(subtitle(for: slot))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    let size = slot.monitor.pixels
                    HStack(spacing: 4) {
                        Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                            .monospacedDigit().foregroundStyle(.secondary)
                        if slot.info != nil, !slot.loading {
                            Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(slot.reason == nil ? localized("Playing") : localized("Paused"))
                                .fontWeight(.medium)
                                .foregroundStyle(slot.reason == nil ? Theme.accent : Color.secondary)
                                .accessibilityHidden(true)
                        } else if !multiple, slot.assignment == nil, !slot.loading {
                            Text(localized("· Not set")).foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 11))
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
                if slot.missingReason != nil || slot.usingOfflineProxyFallback {
                    PanelIcon(name: .triangleAlert, size: 14, color: Theme.caution)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10).frame(height: multiple ? 64 : 48).contentShape(.rect)
            .background(active ? Theme.accent.opacity(0.15) : .clear, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityValue(slot.status)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help("\(slot.monitor.name) · \((slot.activeSource ?? slot.assignment?.source)?.label ?? localized("System Wallpaper")) · \(slot.status)")
    }

    private func subtitle(for slot: DisplaySlot) -> String {
        let base = (slot.activeSource ?? slot.assignment?.source)?.label ?? localized("System Wallpaper")
        let hasDark = slot.assignment?.darkSource != nil ? " 🌙" : ""
        let rule = model.rotationRule(for: slot)
        return (rule.isActive ? "⟳ \(base)" : base) + hasDark
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = model.fileError {
                Text(localized(error)).font(.caption).foregroundStyle(Theme.alert)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 7) {
                let globallyPaused = model.isEffectivelyAllPaused
                Button { model.setAllPaused(!globallyPaused) } label: {
                    PanelLabel(title: globallyPaused ? localized("Resume All") : localized("Pause All"),
                               icon: globallyPaused ? .play : .pause)
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large).disabled(!model.assigned && !globallyPaused)
                Button { showingSettings = true } label: {
                    PanelIcon(name: .settings, isActive: showingSettings)
                }
                .accessibilityLabel(localized("Settings"))
                .controlSize(.large).help(localized("Playback, power saving, and system settings"))
                .popover(isPresented: $showingSettings, arrowEdge: .trailing) {
                    SettingsPopover(model: model)
                        .tint(Theme.accent)
                }
                Button(localized("Quit")) { NSApp.terminate(nil) }
                    .controlSize(.large).fixedSize().help(localized("Quit MistWall and restore the system wallpaper"))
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
            HStack {
                Text(localized("Settings")).font(.system(size: 18, weight: .semibold))
                Spacer()
                @Bindable var localization = Localization.shared
                Picker(localized("Language"), selection: $localization.language) {
                    Text(localized("System Default")).tag(InterfaceLanguage.system)
                    Text(verbatim: "简体中文").tag(InterfaceLanguage.simplifiedChinese)
                    Text(verbatim: "English").tag(InterfaceLanguage.english)
                }
                .controlSize(.small).fixedSize()
            }
            .padding(.bottom, 3)
            // Keep the language picker reachable even when display-specific
            // settings and longer translations exceed the visible screen.
            let available = max(240, (NSScreen.main?.visibleFrame.height ?? 800) - 140)
            ViewThatFits(in: .vertical) {
                groups.fixedSize(horizontal: false, vertical: true)
                ScrollView { groups }.frame(height: available)
            }
            .frame(maxHeight: available)
        }
        .padding(17)
        .frame(width: 388)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 13) {
            playbackGroup
            powerGroup
            systemGroup
            economyGroup
        }
    }

    private var playbackGroup: some View {
        group(localized("Playback")) {
            switchRow(localized("Crossfade between wallpapers"), \.crossfade)
            if multiple {
                Divider()
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(localized("Multi-display mode")).font(.system(size: 12))
                        footnote(model.settings.syncMode.helpText)
                    }
                    Spacer()
                    Picker(localized("Multi-display mode"), selection: Binding(get: { model.settings.syncMode },
                                                  set: { model.setSyncMode($0) })) {
                        ForEach(MultiScreenSyncMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().controlSize(.small).fixedSize()
                }
            }
        }
    }

    private var powerGroup: some View {
        group(localized("Power Saving")) {
            switchRow(localized("Pause when covered"), \.pauseWhenCovered)
                .help(localized("Pause when a full-screen or maximized window covers the desktop, then release the decoder cache after a delay."))
            VStack(alignment: .leading, spacing: 5) {
                switchRow(localized("Resume in Mission Control"), \.playInMissionControl)
                footnote(localized("Uses slightly more power. Playback stays paused in full screen."))
            }
            .padding(.leading, 16)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1).padding(.leading, 4)
            }
            .disabled(!model.settings.pauseWhenCovered)
            Divider()
            switchRow(localized("Pause on battery power"), \.pauseOnBattery)
            Divider()
            switchRow(localized("Pause in Low Power Mode"), \.pauseOnLowPower)
        }
    }

    private var systemGroup: some View {
        group(localized("System Integration")) {
            SwitchRow(isOn: Binding(get: { model.settings.syncStaticFrame },
                                    set: { model.setStaticFrameSync($0) })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("Sync a still frame to Mission Control"))
                    footnote(localized("Replaces the system wallpaper with a video frame. Turn off to restore it."))
                }
            }
            .help(localized("Use a video frame for the system wallpaper and Mission Control thumbnails. The Lock Screen stays static. Turn off to restore the previous wallpaper."))
            Divider()
            SwitchRow(isOn: Binding(get: { model.diagnosticsVisible },
                                    set: { model.diagnosticsVisible = $0 })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localized("Show Display Diagnostics"))
                    footnote(localized("Show frame rate and playback status on each display."))
                }
            }
            .help(localized("Show resolution, source, frame rate, and sleep status in the top left of each display."))
        }
    }

    /// The only place the proxy cache is reported, now that the sidebar no longer carries it.
    private var economyGroup: some View {
        group(localized("Economy Copy")) {
            HStack {
                Text(model.copiesBytes > 0
                     ? localized("Cache size: \(formatByteCount(model.copiesBytes))")
                     : localized("No cached copies. Enable one in display details."))
                    .font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(model.copiesBytes > 0 ? Color.primary : Theme.supportingText)
                Spacer()
                if model.hasRemovableOfflineCopies {
                    Button(localized("Clear Disconnected")) { model.removeOfflineScreenCopies() }
                        .controlSize(.small)
                        .help(localized("Delete copies for disconnected displays and keep their original video assignments."))
                }
            }
            if multiple {
                let candidates = model.economyCandidates().count
                let toOriginal = model.switchable(toEconomy: false).count
                if candidates > 0 || toOriginal > 0 { Divider() }
                if candidates > 0 {
                    Button(localized("Enable Economy Copies (\(candidates))")) { model.enableEconomyForAll() }
                        .controlSize(.small)
                        .help(localized("Create copies for demanding videos one at a time and reuse them across displays."))
                }
                if toOriginal > 0 {
                    Button(localized("Use Originals (\(toOriginal))")) { model.switchCachedMovies(toEconomy: false) }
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
            .font(.system(size: 11)).foregroundStyle(Theme.supportingText)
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
    @State private var showingFraming = false

    private var allPaused: Bool { model.isEffectivelyAllPaused }
    private var busy: Bool { slot.loading || slot.progress != nil }
    private var preview: URL? {
        slot.currentURL ?? (slot.missingReason == nil ? Source.sample.url : nil)
    }
    private var rule: RotationRule { model.rotationRule(for: slot) }
    /// Multi-display mode puts the artwork and the source block side by side.
    private var sideBySide: Bool { number != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if sideBySide {
                HStack(spacing: 16) {
                    artwork.frame(width: 378)
                    playbackCard.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 213)
            } else {
                artwork.frame(minHeight: 220, idealHeight: 296, maxHeight: slot.info == nil ? 328 : 296)
                    .layoutPriority(1)
                playbackCard
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sideBySide ? 24 : 26)
        .padding(.top, sideBySide ? 14 : 22)
        .padding(.bottom, 18)
        .task(id: preview) {
            poster = nil
            guard let preview else { return }
            let next = try? await Movie.poster(url: preview)
            if !Task.isCancelled { poster = next }
        }
        .alert(localized("Couldn’t Apply Wallpaper"), isPresented: Binding(get: { slot.error != nil }, set: { if !$0 { slot.error = nil } })) {
            Button(localized("OK"), role: .cancel) { slot.error = nil }
        } message: { Text(slot.error ?? "") }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            if let number {
                Text("\(number)").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 22, height: 22).background(Theme.accent, in: .circle)
                Text(slot.monitor.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                if slot.monitor.isMain {
                    Text(localized("Main")).font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.supportingText)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.cardFill, in: .capsule)
                }
            } else {
                Text(localized("Live Wallpaper")).font(.system(size: 20, weight: .semibold))
            }
            Spacer(minLength: 8)
            if preview != nil {
                Button { showingFraming.toggle() } label: {
                    Label(localized("Preview"), systemImage: "viewfinder")
                }
                .controlSize(.small).fixedSize()
                .disabled(poster == nil)
                .help(localized("Preview the wallpaper at this display’s aspect ratio"))
                .popover(isPresented: $showingFraming) {
                    framingPreview.tint(Theme.accent)
                }
            }
            if model.canAdvanceNext(for: slot) {
                Button { model.advanceWallpaper(for: slot) } label: {
                    PanelIcon(name: .skipForward, size: 14)
                }
                .controlSize(.small).disabled(busy).help(localized("Switch to the next wallpaper"))
            }
            moreMenu
        }.frame(height: 24)
        .tint(.primary)
    }

    private var favoriteButton: some View {
        let fav = model.settings.isFavorite(slot.activeSource ?? slot.assignment?.source)
        return Button { model.toggleFavorite(for: slot) } label: {
            PanelIcon(name: .star, size: 15, color: fav ? Theme.OnMedia.caution : .white, isActive: fav)
                .frame(width: 28, height: 28)
                .background(.black.opacity(0.48), in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.4)))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? localized("Remove from Favorites") : localized("Add to Favorites"))
        .help(fav ? localized("Remove from Favorites") : localized("Add this wallpaper to Favorites for rotation"))
    }

    /// Everything that is occasional: rotation, the dark-appearance pair, relocation and reset.
    private var moreMenu: some View {
        Menu {
            Section(localized("Auto-Rotation")) { rotationItems }
            if slot.assignment != nil {
                Section(localized("Dark Appearance")) { darkAppearanceItems }
            }
            if slot.missingReason != nil || slot.usingOfflineProxyFallback {
                Divider()
                Button(localized("Locate Original…")) { relocate() }
            }
            if slot.assignment != nil {
                Divider()
                if slot.activeProxyID != nil && !slot.usingOfflineProxyFallback {
                    Button(localized("Delete Economy Copy"), role: .destructive) { slot.removeEconomyCopy() }
                }
                Button(localized("Restore System Wallpaper"), role: .destructive) { slot.clear() }
            }
        } label: {
            Text(localized("More"))
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(busy)
        .accessibilityLabel(localized("More wallpaper actions"))
        .help(localized("Rotation, dark appearance, and reset"))
    }

    // MARK: Source & economy

    /// One card for everything this display plays: which file, how it is framed, and whether it
    /// runs from an economy proxy. All of it is per-display state, so it belongs together, and
    /// each line is the same icon/label/control row the sidebar and settings popover use.
    private var playbackCard: some View {
        Card {
            // The source warning can need two lines in the fixed-height inspector.
            VStack(alignment: .leading, spacing: sideBySide ? (sourceDetail == nil ? 6 : 2) : 11) {
                if sideBySide { Spacer(minLength: 0) }
                sourceRow
                if slot.info != nil {
                    if sideBySide { Spacer(minLength: 0) }
                    sizingRow
                }
                if sideBySide { Spacer(minLength: 0) }
                Divider().padding(.vertical, 1)
                if sideBySide { Spacer(minLength: 0) }
                economyRow
                if sideBySide { Spacer(minLength: 0) }
            }
        }
    }

    private var sourceRow: some View {
        PanelRow(icon: .film, title: localized("Source"),
                 detail: sourceDetail,
                 detailColor: slot.missingReason != nil ? Theme.caution : Theme.supportingText,
                 iconColor: slot.missingReason != nil ? Theme.caution : .secondary) {
            if slot.assignment == nil {
                Button { choose() } label: {
                    PanelLabel(title: localized("Choose Video…"), icon: .folderOpen, size: 14, color: Theme.accent)
                }
                .controlSize(.regular).disabled(busy)
            } else {
                sourceMenu
            }
        }
    }

    /// The rotation rule, or why the original is unreachable: whichever the display is doing now.
    private var sourceDetail: String? {
        if let missing = slot.missingReason {
            if slot.usingOfflineProxyFallback { return localized("\(missing.label) · Using local copy") }
            switch missing {
            case .volumeOffline: return localized("\(missing.label) · Reconnect to resume")
            case .fileMissing: return localized("The original may have moved. Locate it again.")
            }
        }
        guard rule.isActive else { return nil }
        let pool = model.playlistPool(for: slot).count
        let collection = rule.mode == .folder ? (rule.folderURL?.lastPathComponent ?? localized("Folder")) : localized("Favorites")
        let order = rule.shuffle ? localized("Shuffle") : localized("In order")
        let timing = rule.intervalMinutes == 0 ? localized("On wake") : localized("Every \(rule.intervalMinutes) min")
        return localized("\(collection) · \(pool) in rotation · \(order) · \(timing)")
    }

    /// Picking a file, the built-in clip and the catalog are one menu: three buttons' worth of
    /// chrome for an action taken once per display.
    private var sourceMenu: some View {
        let favs = model.favoriteEntries
        let recents = model.recentEntries
        return Menu {
            Button(localized("Choose Video…")) { choose() }
            if slot.assignment?.source != .sample {
                Button(localized("Use Built-in Wallpaper")) { model.selectSource(.sample, on: slot) }
            }
            if !favs.isEmpty {
                Section(localized("Favorite Wallpapers")) {
                    ForEach(favs) { entry in
                        Button { model.applyCatalogEntry(entry, to: slot) } label: {
                            Label(entry.source.label, systemImage: "star.fill")
                        }
                    }
                }
            }
            if !recents.isEmpty {
                Section(localized("Recents")) {
                    ForEach(recents.prefix(10)) { entry in
                        Button(entry.source.label) { model.applyCatalogEntry(entry, to: slot) }
                    }
                }
            }
            if !favs.isEmpty || !recents.isEmpty {
                Divider()
                Menu(localized("Manage History")) {
                    ForEach(favs + recents.prefix(10)) { entry in
                        Button(localized("Remove “\(entry.source.label)”"), role: .destructive) {
                            model.removeCatalogEntry(entry)
                        }
                    }
                }
            }
        } label: {
            Label(localized("Change"), systemImage: "rectangle.stack")
        }
        .controlSize(.small).fixedSize().disabled(busy)
        .help(localized("Choose a local video or pick from Favorites and Recents"))
    }

    private var sizingRow: some View {
        PanelRow(icon: .crop, title: localized("Scaling")) {
            sizingPicker.fixedSize()
        }
    }

    private var sizingPicker: some View {
        Picker(localized("Scaling"), selection: Binding(get: { slot.assignment?.sizing ?? .fill },
                                            set: { slot.setSizing($0) })) {
            ForEach(Sizing.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden().pickerStyle(.segmented).controlSize(.small).disabled(busy)
    }

    // MARK: Artwork

    /// Match the desktop player's frame instead of the artwork card's fixed aspect ratio.
    private var framingPreview: some View {
        let screen = slot.monitor.frame.size
        let scale = min(420 / max(1, screen.width), 290 / max(1, screen.height))
        let size = CGSize(width: screen.width * scale, height: screen.height * scale)
        return VStack(spacing: 12) {
            HStack {
                Text(slot.monitor.name).font(.headline).lineLimit(1)
                Spacer()
                Text(verbatim: "\(Int(slot.monitor.pixels.width)) × \(Int(slot.monitor.pixels.height))")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let poster {
                artworkImage(poster, size: size)
                    .background(.black)
                    .clipShape(.rect(cornerRadius: 6))
            }
            if slot.info != nil {
                HStack {
                    Text(localized("Scaling"))
                    Spacer()
                    sizingPicker
                }
            }
        }
        .frame(width: max(300, size.width))
        .padding(16)
    }

    private func artworkImage(_ image: CGImage, size: CGSize) -> some View {
        let sizing = slot.assignment?.sizing ?? .fill
        return Image(decorative: image, scale: 1)
            .resizable()
            .aspectRatio(sizing == .stretch ? size.width / max(1, size.height) : nil,
                         contentMode: sizing == .fit ? .fit : .fill)
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private var artwork: some View {
        ZStack {
            Color.black.opacity(0.9)
            if preview == nil {
                PanelIcon(name: .imageOff, size: 34, color: .white.opacity(0.6))
                    .accessibilityHidden(true)
            } else if let poster {
                GeometryReader { proxy in
                    artworkImage(poster, size: proxy.size)
                }
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(0.25), location: 0),
                .init(color: .clear, location: 0.42),
                .init(color: .black.opacity(0.82), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    statusChip
                    Spacer(minLength: 8)
                    if slot.missingReason == nil, let gradeInfo = slot.sourceInfo ?? slot.info {
                        gradeBadge(for: gradeInfo)
                    }
                    if slot.assignment != nil { favoriteButton.padding(.leading, 5) }
                }
                Spacer()
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        let title = (slot.activeSource ?? slot.assignment?.source)?.label ?? Source.sample.label
                        Text(title)
                            .font(.system(size: sideBySide ? 14 : 19, weight: .semibold))
                            .lineLimit(2).truncationMode(.middle)
                            .help(title)
                            .padding(.bottom, sideBySide ? 2 : 0)
                        Text(metadata).foregroundStyle(.white.opacity(0.82))
                            .font(.system(size: 11)).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    transportButton.fixedSize()
                }
            }.foregroundStyle(.white).padding(sideBySide ? 15 : 18)
        }
        .clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .strokeBorder(Theme.accent, lineWidth: targeted ? 3 : 0))
        .dropDestination(for: URL.self) { urls, _ in receiveDrop(urls) } isTargeted: { targeted = $0 }
    }

    private var previewStatus: String {
        if slot.loading { return slot.status }
        if preview == nil { return localized("Original unavailable") }
        return slot.info == nil ? localized("Built-in preview") : slot.status
    }

    private var statusChip: some View {
        HStack(spacing: 6) {
            Circle().fill(statusIndicatorColor).frame(width: 6, height: 6)
            Text(previewStatus)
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
                PanelLabel(title: localized("Locate…"), icon: .folderSearch, size: 16, color: .black)
                    .foregroundStyle(.black).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 34)
                    .background(Theme.OnMedia.caution, in: .capsule)
                    .contentShape(.capsule)
            }.buttonStyle(.plain).help(localized("Locate the missing original"))
        } else if slot.info == nil {
            Button { model.selectSource(.sample, on: slot) } label: {
                PanelLabel(title: localized("Apply Built-in Wallpaper"), icon: .imageCheck, size: 16, color: .black)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(.white, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain).disabled(busy)
        } else {
            let paused = allPaused || slot.assignment?.paused == true
            let title = paused ? localized("Resume") : localized("Pause This Display")
            Button {
                if allPaused { model.set(\.allPaused, false) }
                slot.setPaused(!paused)
            } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.94), in: .circle)
                    .contentShape(.circle)
            }.buttonStyle(.plain).help(title).accessibilityLabel(title).disabled(busy)
        }
    }

    @ViewBuilder private func gradeBadge(for info: MovieInfo) -> some View {
        let usingCopy = slot.playingProxy
        let gradeColor: Color = switch info.grade {
        case .direct: Theme.OnMedia.accent
        case .recommendProxy: Theme.OnMedia.caution
        case .softwareWarning: Theme.OnMedia.alert
        }
        let sourceGrade = info.isHDR ? localized("HDR · \(info.grade.title)") : info.grade.title
        let copyLabel = info.isHDR ? localized("SDR Economy Copy") : localized("Economy Copy")
        Text(usingCopy ? copyLabel : sourceGrade)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(usingCopy ? Theme.OnMedia.accent : gradeColor)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.6), in: .capsule)
    }

    private var statusIndicatorColor: Color {
        if slot.missingReason != nil || slot.usingOfflineProxyFallback { return Theme.OnMedia.caution }
        if slot.info != nil && slot.reason == nil { return Theme.OnMedia.accent }
        return .white.opacity(0.8)
    }

    private var metadata: String {
        guard let info = slot.info else {
            if let missing = slot.missingReason {
                if case .volumeOffline = missing { return localized("External drive disconnected") }
                return missing.label
            }
            return localized("1920 × 1080 · 24 fps · Muted loop")
        }
        let sizeText = info.fileSize > 0 ? " · \(formatByteCount(info.fileSize))" : ""
        return "\(Int(info.size.width)) × \(Int(info.size.height)) · \(info.fps.formatted(.number.precision(.fractionLength(0...2)))) fps · \(info.codecName)\(sizeText)"
    }

    private func receiveDrop(_ urls: [URL]) -> Bool {
        guard !busy, let url = urls.first, url.isFileURL else { return false }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            let videos = WallpaperFolderScanner.videos(in: url)
            guard let first = videos.first else {
                slot.error = localized("No MP4 or MOV videos were found in the selected folder.")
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
        guard let assignment = slot.assignment, preview != nil else { return false }
        return (slot.sourceInfo ?? slot.info)?.needsProxy(for: assignment.preset) == true
            || slot.activeProxyID != nil
    }

    private var economyRow: some View {
        let on = slot.assignment?.useProxy == true
        return VStack(alignment: .leading, spacing: sourceDetail == nil ? 14 : 8) {
            PanelRow(icon: .gauge, title: localized("Economy Copy"),
                     detail: economyStatus, progress: slot.progress,
                     iconColor: on ? Theme.accent : .secondary, iconActive: on) {
                HStack(spacing: 10) {
                    if !sideBySide { economyPreset }
                    economyTrailing
                }
            }
            if sideBySide, offersEconomySwitch, slot.progress == nil {
                HStack {
                    Text(on ? localized("Copy preset") : localized("Preferred preset"))
                        .font(.system(size: 12))
                    Spacer()
                    economyPreset
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
                }
                .padding(.leading, panelRowLabelIndent)
            }
        }
        .help(economyDetail)
    }

    @ViewBuilder private var economyPreset: some View {
        if let assignment = slot.assignment, offersEconomySwitch, slot.progress == nil {
            Picker(localized("Preset"), selection: Binding(get: { assignment.preset },
                                            set: { slot.setEconomyPreset($0) })) {
                ForEach(EconomyPreset.allCases, id: \.self) { preset in
                    Text(preset == .balanced ? localized("Balanced · Default") : preset.title).tag(preset)
                }
            }
            .labelsHidden().controlSize(.small).fixedSize()
            .disabled(busy || slot.usingOfflineProxyFallback)
            .help(assignment.preset.summary)
        }
    }

    @ViewBuilder private var economyTrailing: some View {
        if slot.progress != nil {
            Button { slot.cancel() } label: { PanelIcon(name: .x, size: 13, color: .secondary) }
                .buttonStyle(.plain).help(localized("Cancel copy creation"))
        } else if let assignment = slot.assignment, offersEconomySwitch {
            Toggle(localized("Economy Copy"), isOn: Binding(get: { assignment.useProxy },
                                          set: { slot.useEconomy($0) }))
                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                .disabled(busy || slot.usingOfflineProxyFallback)
        }
    }

    private static func specs(_ size: CGSize, _ fps: Double) -> String {
        "\(Int(size.width)) × \(Int(size.height)) · \(Int(fps.rounded())) fps"
    }

    /// Deliberately terse and parallel across states, so the row reads as a status, not a
    /// paragraph. `economyDetail` carries the full comparison in the tooltip.
    private var economyStatus: String {
        guard let assignment = slot.assignment else { return localized("Choose a video to create a copy") }
        if preview == nil { return localized("Restore the original to create a copy") }
        if let progress = slot.progress {
            return localized("Creating copy · \(Int((progress * 100).rounded()))%")
        }
        if slot.usingOfflineProxyFallback, let current = slot.info {
            return localized("Original offline · Copy \(Self.specs(current.size, Double(current.fps)))")
        }
        if slot.playingProxy, let current = slot.info {
            let copySize = slot.proxyFileBytes ?? current.fileSize
            if copySize > 0 {
                return localized("\(Self.specs(current.size, Double(current.fps))) · Uses \(formatByteCount(copySize))")
            }
            return localized("Playing copy · \(Self.specs(current.size, Double(current.fps)))")
        }
        if slot.activeProxyID != nil, let bytes = slot.proxyFileBytes {
            return localized("Copy ready · \(formatByteCount(bytes)) · Switch instantly")
        }
        if let orig = slot.sourceInfo {
            guard orig.needsProxy(for: assignment.preset) else { return localized("The original already plays efficiently") }
            let est = orig.estimateProxy(for: assignment.preset)
            let specs = localized("Estimate: \(Self.specs(est.size, est.fps)) · \(formatByteCount(est.estimatedBytes))")
            let action = orig.isHDR ? localized("Play an SDR copy and keep the HDR original") : localized("Create or reuse a copy")
            return action + (sideBySide ? "\n" : " · ") + specs
        }
        return localized("HEVC copy available without B-frames")
    }

    /// The full before/after comparison, shown on hover rather than spelled out in the row.
    private var economyDetail: String {
        guard let assignment = slot.assignment else {
            return localized("Choose a high-resolution or high-frame-rate video to create a local HEVC copy. You can switch back at any time.")
        }
        let preset = assignment.preset
        let orig = slot.sourceInfo
        if slot.usingOfflineProxyFallback, let current = slot.info {
            let bytes = slot.proxyFileBytes.map { " · \(formatByteCount($0))" } ?? ""
            return localized("The original drive is offline. Playing a local copy (\(Int(current.size.width))×\(Int(current.size.height)) · \(Int(current.fps.rounded())) fps\(bytes)).")
        }
        if slot.playingProxy, let current = slot.info {
            let copySize = slot.proxyFileBytes ?? current.fileSize
            if let orig, orig.fileSize > 0, copySize > 0 {
                return localized("Original \(Self.specs(orig.size, Double(orig.fps))) (\(formatByteCount(orig.fileSize))) → Copy \(Self.specs(current.size, Double(current.fps))) (\(formatByteCount(copySize)))")
            }
            return localized("Playing a local copy (\(Int(current.size.width))×\(Int(current.size.height)) · \(Int(current.fps.rounded())) fps). Turn off to use the original.")
        }
        if slot.activeProxyID != nil, let bytes = slot.proxyFileBytes {
            return localized("A local copy is ready (\(formatByteCount(bytes))). Switch instantly without encoding again.")
        }
        if let orig {
            if !orig.needsProxy(for: preset) {
                return localized("The original already supports efficient hardware decoding (≤\(Int(preset.maxShortEdge))p · ≤\(Int(preset.maxFPS)) fps). No conversion needed.")
            }
            let est = orig.estimateProxy(for: preset)
            return localized("Original \(Int(orig.size.width))×\(Int(orig.size.height)) · \(Int(orig.fps.rounded())) fps (\(formatByteCount(orig.fileSize))) → Estimated copy \(Int(est.size.width))×\(Int(est.size.height)) · \(Int(est.fps.rounded())) fps (about \(formatByteCount(est.estimatedBytes)))")
        }
        return localized("Create an HEVC copy without B-frames (\(preset.summary)). Switch back to the original at any time.")
    }

    // MARK: Rotation & dark appearance menu items

    @ViewBuilder private var rotationItems: some View {
        Button {
            model.setRotationRule(RotationRule(mode: .off), for: slot)
        } label: {
            if rule.mode == .off { Label(localized("Loop One Video"), systemImage: "checkmark") }
            else { Text(localized("Loop One Video")) }
        }

        let favCount = model.favoriteEntries.count
        Button {
            var next = rule
            next.mode = .favorites
            model.setRotationRule(next, for: slot)
        } label: {
            let title = localized("Rotate Favorites (\(favCount))")
            if rule.mode == .favorites { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }.disabled(favCount < 2 && rule.mode != .favorites)

        Button {
            chooseRotationFolder()
        } label: {
            let folderName = rule.folderURL.map { localized("Folder: \($0.lastPathComponent)") } ?? localized("Choose Rotation Folder…")
            if rule.mode == .folder { Label(folderName, systemImage: "checkmark") }
            else { Text(folderName) }
        }

        if rule.isActive {
            Menu(localized("Rotation Options")) {
                Button {
                    var next = rule
                    next.shuffle.toggle()
                    model.setRotationRule(next, for: slot)
                } label: {
                    if rule.shuffle { Label(localized("Shuffle Order"), systemImage: "checkmark") }
                    else { Text(localized("Shuffle Order")) }
                }
                Section(localized("Change Wallpaper")) {
                    ForEach([5, 15, 30, 60, 0], id: \.self) { mins in
                        let label = mins == 0 ? localized("On Wake or Manually") : localized("Every \(mins) min")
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
            Text(localized("Current: \(darkSource.label)"))
            Button(localized("Change Dark Video…")) { chooseDarkVideo() }
            Button(localized("Use the Same Video All Day"), role: .destructive) { slot.setDarkSource(nil) }
        } else {
            Button(localized("Choose Dark Mode Video…")) { chooseDarkVideo() }
        }
        let candidates = model.favoriteEntries + model.recentEntries.prefix(6)
        if !candidates.isEmpty {
            Menu(localized("Choose from Library")) {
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
        picker.prompt = localized("Set as Wallpaper")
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
        picker.title = localized("Choose a Wallpaper Rotation Folder")
        picker.prompt = localized("Use for Rotation")
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            guard result == .OK, let folder = picker.url else { return }
            let videos = WallpaperFolderScanner.videos(in: folder)
            guard !videos.isEmpty else {
                slot.error = localized("No MP4 or MOV videos were found in this folder.")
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
        picker.title = localized("Choose a Video for Dark Mode")
        picker.prompt = localized("Use in Dark Mode")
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
        picker.title = localized("Locate the Original Video")
        picker.prompt = localized("Link Video")
        guard let window = NSApp.keyWindow else { return }
        picker.beginSheetModal(for: window) { result in
            if result == .OK, let url = picker.url { slot.relocate(to: url) }
        }
    }
}
