import AppKit
import OSLog
import ServiceManagement
import SwiftUI
import WallpaperCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let controller = WallController(files: SettingsFiles(
        root: URL.applicationSupportDirectory.appending(path: "MistWall", directoryHint: .isDirectory)
    ))
    private var item: NSStatusItem?
    private var panel: NSWindow?
    private let log = Logger(subsystem: "local.MistWall", category: "Application")

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: "local.MistWall")
            .first(where: { $0 != NSRunningApplication.current && !$0.isTerminated }),
           let url = other.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
            NSApp.terminate(nil)
            return
        }
        WallController.shared = controller
        controller.start()
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.setAccessibilityIdentifier("MistWallStatus")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        item = status
        Localization.shared.onChange = { [weak self] in self?.updateLanguage() }
        updateLanguage()
        log.info("Application ready")
        let startHidden = CommandLine.arguments.contains("--background") || controller.settings.launchInBackground
        if !startHidden { showPanel() }
    }

    private func updateLanguage() {
        guard let status = item else { return }
        panel?.title = localized("MistWall")
        status.button?.image = NSImage(systemSymbolName: "mountain.2.fill", accessibilityDescription: localized("MistWall"))
        status.button?.toolTip = localized("MistWall · Live Wallpaper")
        status.button?.setAccessibilityLabel(localized("MistWall"))
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: localized("Quit MistWall"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let file = NSMenu(title: localized("File"))
        file.addItem(withTitle: localized("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file
        NSApp.mainMenu = main
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ symbol: String?, _ action: Selector?, represented: Any? = nil, into targetMenu: NSMenu = menu) -> NSMenuItem {
            let row = targetMenu.addItem(withTitle: title, action: action, keyEquivalent: "")
            if let symbol {
                row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
            row.target = action == nil ? nil : self
            row.representedObject = represented
            return row
        }

        add(localized("Open MistWall…"), "mountain.2", #selector(showPanel))
        if controller.canAdvanceNext() {
            add(localized("Next Wallpaper"), "forward.end.fill", #selector(advanceAll))
        }
        if controller.assigned {
            let paused = controller.isEffectivelyAllPaused
            add(paused ? localized("Resume All") : localized("Pause All"), paused ? "play.fill" : "pause.fill", #selector(togglePause))
        }

        if !controller.slots.isEmpty {
            menu.addItem(.separator())
            for (index, slot) in controller.slots.enumerated() {
                let prefix = controller.slots.count > 1 ? "\(index + 1) · " : ""
                let clip = (slot.activeSource ?? slot.assignment?.source)?.label ?? localized("System Wallpaper")
                let parent = NSMenuItem(title: "\(prefix)\(slot.monitor.name) · \(slot.status)", action: nil, keyEquivalent: "")
                parent.image = NSImage(systemSymbolName: slot.monitor.builtIn ? "laptopcomputer" : "display", accessibilityDescription: nil)
                let sub = NSMenu()
                let header = NSMenuItem(title: localized("Current: \(clip)"), action: nil, keyEquivalent: "")
                header.isEnabled = false
                sub.addItem(header)

                if let assignment = slot.assignment {
                    let isPaused = controller.isEffectivelyAllPaused || assignment.paused
                    add(isPaused ? localized("Resume This Display") : localized("Pause This Display"),
                        isPaused ? "play.fill" : "pause.fill",
                        #selector(toggleSlotPause(_:)),
                        represented: slot.id,
                        into: sub)
                    if controller.canAdvanceNext(for: slot) {
                        add(localized("Next on This Display"), "forward.end", #selector(advanceSlot(_:)), represented: slot.id, into: sub)
                    }
                    let hasProxy = slot.activeProxyID != nil || (slot.sourceInfo ?? slot.info)?.needsProxy(for: assignment.preset) == true
                    if hasProxy && !slot.usingOfflineProxyFallback {
                        add(assignment.useProxy ? localized("Use Original") : localized("Use Economy Copy"),
                            "leaf",
                            #selector(toggleSlotEconomy(_:)),
                            represented: slot.id,
                            into: sub)
                    }
                    sub.addItem(.separator())
                    add(localized("Restore System Wallpaper"), "xmark.circle", #selector(clearSlot(_:)), represented: slot.id, into: sub)
                } else {
                    add(localized("Use Built-in Wallpaper"), "sparkles", #selector(applySampleToSlot(_:)), represented: slot.id, into: sub)
                }
                parent.submenu = sub
                menu.addItem(parent)
            }
        }

        let toEco = controller.switchable(toEconomy: true).count
        let toRaw = controller.switchable(toEconomy: false).count
        if controller.slots.count > 1 && (toEco > 0 || toRaw > 0) {
            menu.addItem(.separator())
            if toEco > 0 {
                add(localized("Use Cached Economy Copies (\(toEco))"), "leaf.fill", #selector(batchToEconomy))
            }
            if toRaw > 0 {
                add(localized("Use Originals (\(toRaw))"), "film", #selector(batchToOriginal))
            }
        }

        menu.addItem(.separator())
        let loginEnabled = SMAppService.mainApp.status == .enabled
        let loginRow = add(localized("Launch in Background at Login"), loginEnabled ? "checkmark.circle.fill" : "circle", #selector(toggleLoginItem))
        loginRow.state = loginEnabled ? .on : .off
        add(controller.diagnosticsVisible ? localized("Hide Display Diagnostics") : localized("Show Display Diagnostics"), "waveform", #selector(toggleDiagnostics))

        menu.addItem(.separator())
        add(localized("Quit MistWall"), "power", #selector(quit))
    }

    @objc func togglePause() { controller.setAllPaused(!controller.isEffectivelyAllPaused) }
    @objc func advanceAll() { _ = controller.advanceWallpaper(for: nil) }
    @objc func batchToEconomy() { controller.switchCachedMovies(toEconomy: true) }
    @objc func batchToOriginal() { controller.switchCachedMovies(toEconomy: false) }
    @objc func toggleDiagnostics() { controller.diagnosticsVisible.toggle() }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func toggleSlotPause(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let slot = controller.slots.first(where: { $0.id == id }) else { return }
        let effectivelyPaused = controller.isEffectivelyAllPaused || (slot.assignment?.paused ?? false)
        if controller.isEffectivelyAllPaused { controller.setAllPaused(false) }
        slot.setPaused(!effectivelyPaused)
    }

    @objc func advanceSlot(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let slot = controller.slots.first(where: { $0.id == id }) else { return }
        _ = controller.advanceWallpaper(for: slot)
    }

    @objc func toggleSlotEconomy(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let slot = controller.slots.first(where: { $0.id == id }),
              let current = slot.assignment else { return }
        slot.useEconomy(!current.useProxy)
    }

    @objc func clearSlot(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let slot = controller.slots.first(where: { $0.id == id }) else { return }
        slot.clear()
    }

    @objc func applySampleToSlot(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let slot = controller.slots.first(where: { $0.id == id }) else { return }
        controller.selectSource(.sample, on: slot)
    }

    @objc func toggleLoginItem() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                controller.set(\.launchInBackground, false)
            } else {
                try SMAppService.mainApp.register()
                controller.set(\.launchInBackground, true)
            }
        } catch {
            log.error("Login item registration failed: \(error.localizedDescription, privacy: .public)")
            showPanel()
            controller.selected?.error = localized("Couldn’t change the login item. Check that MistWall is in /Applications and allowed in System Settings. \(error.localizedDescription)")
        }
    }

    @objc func showPanel() {
        if panel == nil {
            let multiple = controller.slots.count > 1
            let size = ControlPanel.size(multiple: multiple)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = localized("MistWall")
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = !multiple
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.delegate = self
            let hosting = NSHostingView(rootView: ControlPanel(onModeChange: { [weak window] multiple in
                guard let window else { return }
                let newSize = ControlPanel.size(multiple: multiple)
                let frame = NSRect(x: window.frame.midX - newSize.width / 2, y: window.frame.maxY - newSize.height,
                                   width: newSize.width, height: newSize.height)
                window.isMovableByWindowBackground = !multiple
                window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
            }, model: controller))
            hosting.safeAreaRegions = []
            hosting.sizingOptions = []
            window.contentView = hosting
            window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
            window.center()
            panel = window
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
        log.info("Controls shown")
    }

    func windowWillClose(_ notification: Notification) {
        panel?.contentView = nil
        panel = nil
        Task { await PosterCache.shared.clearMemory() }
        log.info("Controls closed")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
