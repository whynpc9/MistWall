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
        status.button?.image = NSImage(systemSymbolName: "mountain.2.fill", accessibilityDescription: "岚映 MistWall")
        status.button?.toolTip = "岚映 · 动态壁纸"
        status.button?.setAccessibilityLabel("岚映 MistWall")
        status.button?.setAccessibilityIdentifier("MistWallStatus")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        item = status
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出岚映", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = appMenu
        let file = NSMenu(title: "文件")
        file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = file
        NSApp.mainMenu = main
        log.info("Application ready")
        let startHidden = CommandLine.arguments.contains("--background") || controller.settings.launchInBackground
        if !startHidden { showPanel() }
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

        add("打开岚映…", "mountain.2", #selector(showPanel))
        if controller.canAdvanceNext() {
            add("下一张壁纸", "forward.end.fill", #selector(advanceAll))
        }
        if controller.assigned {
            let paused = controller.isEffectivelyAllPaused
            add(paused ? "继续播放全部" : "暂停全部", paused ? "play.fill" : "pause.fill", #selector(togglePause))
        }

        if !controller.slots.isEmpty {
            menu.addItem(.separator())
            for (index, slot) in controller.slots.enumerated() {
                let prefix = controller.slots.count > 1 ? "\(index + 1) · " : ""
                let clip = (slot.activeSource ?? slot.assignment?.source)?.label ?? "系统壁纸"
                let parent = NSMenuItem(title: "\(prefix)\(slot.monitor.name)（\(slot.status)）", action: nil, keyEquivalent: "")
                parent.image = NSImage(systemSymbolName: slot.monitor.builtIn ? "laptopcomputer" : "display", accessibilityDescription: nil)
                let sub = NSMenu()
                let header = NSMenuItem(title: "当前：\(clip)", action: nil, keyEquivalent: "")
                header.isEnabled = false
                sub.addItem(header)

                if let assignment = slot.assignment {
                    let isPaused = controller.isEffectivelyAllPaused || assignment.paused
                    add(isPaused ? "继续此屏" : "暂停此屏",
                        isPaused ? "play.fill" : "pause.fill",
                        #selector(toggleSlotPause(_:)),
                        represented: slot.id,
                        into: sub)
                    if controller.canAdvanceNext(for: slot) {
                        add("切到下一张", "forward.end", #selector(advanceSlot(_:)), represented: slot.id, into: sub)
                    }
                    let hasProxy = slot.activeProxyID != nil || (slot.sourceInfo ?? slot.info)?.needsProxy(for: assignment.preset) == true
                    if hasProxy && !slot.usingOfflineProxyFallback {
                        add(assignment.useProxy ? "切回原片" : "启用节能副本",
                            "leaf",
                            #selector(toggleSlotEconomy(_:)),
                            represented: slot.id,
                            into: sub)
                    }
                    sub.addItem(.separator())
                    add("恢复系统壁纸", "xmark.circle", #selector(clearSlot(_:)), represented: slot.id, into: sub)
                } else {
                    add("使用内置壁纸", "sparkles", #selector(applySampleToSlot(_:)), represented: slot.id, into: sub)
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
                add("全部切至已有节能副本（\(toEco) 屏）", "leaf.fill", #selector(batchToEconomy))
            }
            if toRaw > 0 {
                add("全部切回原片（\(toRaw) 屏）", "film", #selector(batchToOriginal))
            }
        }

        menu.addItem(.separator())
        let loginEnabled = SMAppService.mainApp.status == .enabled
        let loginRow = add("登录时后台自启", loginEnabled ? "checkmark.circle.fill" : "circle", #selector(toggleLoginItem))
        loginRow.state = loginEnabled ? .on : .off
        add(controller.diagnosticsVisible ? "关闭屏幕诊断浮层" : "显示屏幕诊断浮层", "waveform", #selector(toggleDiagnostics))

        menu.addItem(.separator())
        add("退出岚映", "power", #selector(quit))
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
            controller.selected?.error = "无法更改登录项（请确认应用位于 /Applications 且已在系统设置中允许）：\(error.localizedDescription)"
        }
    }

    @objc func showPanel() {
        if panel == nil {
            let multiple = controller.slots.count > 1
            let size = ControlPanel.size(multiple: multiple)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "岚映 · MistWall"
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
