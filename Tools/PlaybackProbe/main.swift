// Separate ad-hoc signed .app, never shipped with MistWall. Uses the same desktop window and renderer.
import AppKit
import Darwin
import WallpaperCore

struct Usage {
    var time = ProcessInfo.processInfo.systemUptime
    var usage = rusage()
    var footprint: UInt64 = 0
    init() {
        getrusage(RUSAGE_SELF, &usage)
        var info = rusage_info_v4()
        let code = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        if code == 0 { footprint = info.ri_phys_footprint }
    }
    var cpu: Double {
        let u = usage.ru_utime, s = usage.ru_stime
        return Double(u.tv_sec + s.tv_sec) + Double(u.tv_usec + s.tv_usec) * 1e-6
    }
}

@MainActor final class Probe: NSObject, NSApplicationDelegate {
    var players = [DesktopPlayer]()
    var durations = [Double]()
    var output: URL!
    var lines = ""
    func write(_ line: String) {
        lines += line + "\n"
        try? lines.write(to: output, atomically: true, encoding: .utf8)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await run() } catch { write("FAIL \(error)") }
            players.forEach { $0.stop() }
            NSApp.terminate(nil)
        }
    }

    func run() async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        output = URL(filePath: args.removeFirst())
        let duration = Int(args.removeFirst())!
        let target = args.removeFirst()
        let paths = args
        let frame = NSScreen.screens.first!.frame
        write("pid=\(getpid()) mode=\(target) frame=\(frame) sources=\(paths.count)")
        let split = paths.count == 1 ? 1.0 : 2.0
        let size = CGSize(width: frame.width / split, height: frame.height / split)
        for (i, path) in paths.enumerated() {
            let source = try await Movie(url: URL(filePath: path))
            let movie: Movie
            if target == "economy" {
                let url = output.deletingLastPathComponent().appending(path: "proxy-\(i).mov")
                try await source.exportEconomy(to: url) { _ in }
                movie = try await Movie(url: url)
            } else { movie = source }
            let info = movie.info
            write("clip=\(i) size=\(info.size) codec=\(info.codecName) fps=\(info.fps) hwSupport=\(info.supportsHardware) seconds=\(info.duration)")
            let rect = CGRect(x: frame.minX + CGFloat(i%2)*size.width, y: frame.minY + CGFloat(i/2)*size.height,
                              width: size.width, height: size.height)
            let player = DesktopPlayer(movie: movie, frame: rect, sizing: .fill)
            player.onFailure = { [weak self] in self?.write("FAIL pipeline \(i)") }
            players.append(player)
            durations.append(info.duration)
        }
        for _ in 0..<80 {
            if players.allSatisfy({ $0.ready && $0.playing }) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        write("ready=\(players.map(\.ready)) visible=\(players.map(\.visible)) playing=\(players.map(\.playing))")
        guard players.allSatisfy({ $0.ready && $0.playing }) else { write("FAIL startup"); return }
        try await Task.sleep(for: .seconds(2))
        try await measure("playing", duration, shouldPlay: true)
        if target == "cover" {
            let cover = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            cover.backgroundColor = .windowBackgroundColor
            cover.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
            cover.isOpaque = true
            cover.ignoresMouseEvents = true
            cover.orderFrontRegardless()
            try await Task.sleep(for: .seconds(1))
            write("covered=\(players.map { !$0.visible })")
            try await measure("covered", 3, shouldPlay: false)
            cover.orderOut(nil)
        } else {
            players.forEach { $0.configure(PlaybackPolicy(), paused: true) }
            try await Task.sleep(for: .seconds(1))
            try await measure("paused", 5, shouldPlay: false)
            players.forEach { $0.configure(PlaybackPolicy(), paused: false) }
        }
        try await Task.sleep(for: .milliseconds(600))
        try await measure("resumed", 2, shouldPlay: true)
        if players.count == 4 {
            players[1].configure(PlaybackPolicy(), paused: true)
            let samples = players.map(\.position)
            let counters = players.map(\.loops)
            try await Task.sleep(for: .seconds(2))
            for (i, player) in players.enumerated() {
                let delta = elapsed(i, samples, counters)
                if abs(delta - (i == 1 ? 0 : 2)) > 0.4 || player.playing != (i != 1) {
                    write("FAIL isolation lane=\(i) delta=\(delta)")
                }
            }
            write("onePaused playing=\(players.map(\.playing))")
        }
        write("DONE")
    }

    private func elapsed(_ i: Int, _ samples: [Double], _ counters: [Int]) -> Double {
        players[i].position - samples[i] + Double(players[i].loops - counters[i]) * durations[i]
    }

    func measure(_ name: String, _ seconds: Int, shouldPlay: Bool) async throws {
        let start = Usage()
        let initial = players.map(\.position)
        let loops = players.map(\.loops)
        try await Task.sleep(for: .seconds(seconds))
        let end = Usage()
        let elapsed = end.time-start.time
        let cpu = 100*(end.cpu-start.cpu)/elapsed
        let footprint = Double(end.footprint)/1048576
        write(String(format: "%@ elapsed=%.2f cpu=%.3f%% footprint=%.1fMiB", name, elapsed, cpu, footprint))
        write("positions=\(initial) -> \(players.map(\.position)) loops=\(players.map(\.loops))")
        for (i,p) in players.enumerated() {
            let delta = self.elapsed(i, initial, loops)
            if !p.ready || p.playing != shouldPlay || !delta.isFinite ||
               abs(delta - (shouldPlay ? elapsed : 0)) > (shouldPlay ? 0.4 : 0.05) {
                write("FAIL \(name) lane=\(i) delta=\(delta)")
            }
        }
    }
}

let app = NSApplication.shared
let probe = Probe()
app.delegate = probe
app.setActivationPolicy(.accessory)
app.run()
