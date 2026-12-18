// Observe an existing process without injecting a timer into the wallpaper renderer.
import Darwin
import Foundation

struct Reading {
    let time: TimeInterval
    let cpu: Double
    let footprint: Double
    let wakeups: UInt64
    let disk: UInt64

    init(pid: pid_t) {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { perror("proc_pid_rusage"); exit(1) }
        time = ProcessInfo.processInfo.systemUptime
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        cpu = Double(info.ri_user_time + info.ri_system_time) * Double(base.numer) / Double(base.denom) * 1e-9
        footprint = Double(info.ri_phys_footprint) / 1048576
        wakeups = info.ri_interrupt_wkups
        disk = info.ri_diskio_byteswritten
    }
}

guard CommandLine.arguments.count == 3, let pid = pid_t(CommandLine.arguments[1]),
      let count = Int(CommandLine.arguments[2]), count > 0 else {
    print("usage: xcrun swift script/measure.swift <pid> <number of 10-second intervals>")
    exit(2)
}

let initial = Reading(pid: pid)
var previous = initial
print(String(format:"start pid=%d footprint=%.2f MiB", pid, initial.footprint))
for _ in 0..<count {
    Thread.sleep(forTimeInterval: 10)
    let end = Reading(pid: pid)
    let cpu = 100 * (end.cpu - previous.cpu) / (end.time - previous.time)
    print(String(format:"%5.1fs CPU=%5.2f%% footprint=%.2f MiB", end.time-initial.time, cpu, end.footprint))
    previous = end
}
let elapsed = previous.time - initial.time
print(String(format:"average CPU=%.3f%% interrupt wakeups/s=%.2f disk writes=%.2f KiB",
    100 * (previous.cpu-initial.cpu) / elapsed, Double(previous.wakeups-initial.wakeups)/elapsed,
    Double(previous.disk-initial.disk)/1024))
