import AppKit
import SwiftUI
import OSLog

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
        if !CommandLine.arguments.contains("--background") { showPanel() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ symbol: String, _ action: Selector) {
            let row = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            row.target = self
        }
        add("打开岚映…", "mountain.2", #selector(showPanel))
        if controller.assigned {
            let paused = controller.settings.allPaused
            add(paused ? "继续播放全部" : "暂停全部", paused ? "play.fill" : "pause.fill", #selector(togglePause))
        }
        menu.addItem(.separator())
        add("退出岚映", "power", #selector(quit))
    }

    @objc func togglePause() { controller.set(\.allPaused, !controller.settings.allPaused) }
    @objc func quit() { NSApp.terminate(nil) }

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
