#!/usr/bin/env python3
"""
Standardized same-machine macOS dynamic wallpaper benchmark harness.

Measures main/pipeline process CPU%, phys_footprint (MiB), interrupt wakeups/s, disk writes (KiB),
VTDecoderXPCService CPU%, WindowServer CPU%, and optional non-interactive `powermetrics` package power.

Peer groups:
  Overlay peers:
    - mistwall               -> ['MistWall']
    - lively                 -> ['Lively']
    - muralume               -> ['Muralume']
    - wallflow               -> ['WallFlow']
    - desktop-video-wallpaper-> ['Desktop Video Wallpaper']
  System wallpaper pipeline peers (MUST include macOS wallpaper daemons & actual extension executables):
    - phosphene              -> ['Phosphene', 'PhospheneExtension', 'WallpaperAgent', 'WallpaperVideoExtension', 'WallpaperExtension']
    - driftwood              -> ['Driftwood', 'DriftwoodWallpaperExtension', 'WallpaperAgent', 'WallpaperVideoExtension', 'WallpaperExtension']
"""

import argparse
import ctypes
import json
import os
import re
import subprocess
import time

TARGETS = {
    "mistwall": {
        "pipeline": "desktop-overlay",
        "required_any": ["MistWall"],
        "processes": ["MistWall"],
    },
    "lively": {
        "pipeline": "desktop-overlay",
        "required_any": ["Lively"],
        "processes": ["Lively"],
    },
    "muralume": {
        "pipeline": "desktop-overlay",
        "required_any": ["Muralume"],
        "processes": ["Muralume"],
    },
    "wallflow": {
        "pipeline": "desktop-overlay",
        "required_any": ["WallFlow"],
        "processes": ["WallFlow"],
    },
    "desktop-video-wallpaper": {
        "pipeline": "desktop-overlay",
        "required_any": ["Desktop Video Wallpaper"],
        "processes": ["Desktop Video Wallpaper"],
    },
    "phosphene": {
        "pipeline": "system-wallpaper-extension",
        "required_any": ["Phosphene", "PhospheneExtension"],
        "processes": [
            "Phosphene",
            "PhospheneExtension",
            "WallpaperAgent",
            "WallpaperVideoExtension",
            "WallpaperExtension",
        ],
    },
    "driftwood": {
        "pipeline": "system-wallpaper-extension",
        "required_any": ["Driftwood", "DriftwoodWallpaperExtension"],
        "processes": [
            "Driftwood",
            "DriftwoodWallpaperExtension",
            "WallpaperAgent",
            "WallpaperVideoExtension",
            "WallpaperExtension",
        ],
    },
}

SHARED_SERVICES = ("VTDecoderXPCService", "WindowServer")

RUSAGE_INFO_V4 = 4
_libproc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")


class _MachTimebaseInfo(ctypes.Structure):
    _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]


_tb = _MachTimebaseInfo()
_libproc.mach_timebase_info(ctypes.byref(_tb))
_TIMEBASE_NS = float(_tb.numer) / float(_tb.denom or 1)


class _RUsageInfoV4(ctypes.Structure):
    _fields_ = [
        ("ri_uuid", ctypes.c_uint8 * 16),
        ("ri_user_time", ctypes.c_uint64),
        ("ri_system_time", ctypes.c_uint64),
        ("ri_pkg_idle_wkups", ctypes.c_uint64),
        ("ri_interrupt_wkups", ctypes.c_uint64),
        ("ri_pageins", ctypes.c_uint64),
        ("ri_wired_size", ctypes.c_uint64),
        ("ri_resident_size", ctypes.c_uint64),
        ("ri_phys_footprint", ctypes.c_uint64),
        ("ri_proc_start_abstime", ctypes.c_uint64),
        ("ri_proc_exit_abstime", ctypes.c_uint64),
        ("ri_child_user_time", ctypes.c_uint64),
        ("ri_child_system_time", ctypes.c_uint64),
        ("ri_child_pkg_idle_wkups", ctypes.c_uint64),
        ("ri_child_interrupt_wkups", ctypes.c_uint64),
        ("ri_child_pageins", ctypes.c_uint64),
        ("ri_child_elapsed_abstime", ctypes.c_uint64),
        ("ri_diskio_bytesread", ctypes.c_uint64),
        ("ri_diskio_byteswritten", ctypes.c_uint64),
        ("ri_cpu_time_qos_default", ctypes.c_uint64),
        ("ri_cpu_time_qos_maintenance", ctypes.c_uint64),
        ("ri_cpu_time_qos_background", ctypes.c_uint64),
        ("ri_cpu_time_qos_utility", ctypes.c_uint64),
        ("ri_cpu_time_qos_legacy", ctypes.c_uint64),
        ("ri_cpu_time_qos_user_initiated", ctypes.c_uint64),
        ("ri_cpu_time_qos_user_interactive", ctypes.c_uint64),
        ("ri_billed_system_time", ctypes.c_uint64),
        ("ri_serviced_system_time", ctypes.c_uint64),
        ("ri_logical_writes", ctypes.c_uint64),
        ("ri_lifetime_max_phys_footprint", ctypes.c_uint64),
        ("ri_instructions", ctypes.c_uint64),
        ("ri_cycles", ctypes.c_uint64),
        ("ri_billed_energy", ctypes.c_uint64),
        ("ri_serviced_energy", ctypes.c_uint64),
        ("ri_interval_max_phys_footprint", ctypes.c_uint64),
        ("ri_runnable_time", ctypes.c_uint64),
    ]


def pid_rusage(pid):
    info = _RUsageInfoV4()
    rc = _libproc.proc_pid_rusage(ctypes.c_int(pid), ctypes.c_int(RUSAGE_INFO_V4), ctypes.byref(info))
    if rc != 0:
        return None
    cpu_sec = (info.ri_user_time + info.ri_system_time) * _TIMEBASE_NS * 1e-9
    return {
        "cpu_sec": cpu_sec,
        "footprint_bytes": int(info.ri_phys_footprint),
        "rss_bytes": int(info.ri_resident_size),
        "wakeups": int(info.ri_interrupt_wkups),
        "disk_write_bytes": int(info.ri_diskio_byteswritten),
        "exact_rusage": True,
    }


def parse_ps_cpu(text):
    days = 0
    if "-" in text:
        d_part, text = text.split("-", 1)
        days = int(d_part)
    parts = [float(p) for p in text.split(":")]
    sec = 0.0
    for p in parts:
        sec = sec * 60.0 + p
    return days * 86400.0 + sec


def snapshot(target_names):
    wanted = set(target_names) | set(SHARED_SERVICES)
    out = subprocess.check_output(["ps", "-axo", "pid=,time=,rss=,comm="], text=True)
    buckets = {name: {} for name in wanted}
    for line in out.splitlines():
        fields = line.strip().split(None, 3)
        if len(fields) < 4:
            continue
        pid_s, cpu_s, rss_s, comm_path = fields
        exe = os.path.basename(comm_path.strip())
        if exe not in buckets:
            continue
        pid = int(pid_s)
        ru = pid_rusage(pid)
        if ru is not None:
            buckets[exe][pid] = ru
        else:
            buckets[exe][pid] = {
                "cpu_sec": parse_ps_cpu(cpu_s),
                "footprint_bytes": int(rss_s) * 1024,
                "rss_bytes": int(rss_s) * 1024,
                "wakeups": 0,
                "disk_write_bytes": 0,
                "exact_rusage": False,
            }
    return time.monotonic(), buckets


def sum_delta(prev_map, cur_map, key):
    total = 0.0
    for pid, cur in cur_map.items():
        if pid in prev_map:
            d = cur[key] - prev_map[pid][key]
            if d >= 0:
                total += d
        else:
            total += cur[key]
    return total


def sample_powermetrics_watts(duration_s):
    """Attempts non-interactive `sudo -n powermetrics` for CPU/GPU/Combined power in mW/W."""
    check = subprocess.run(["sudo", "-n", "true"], capture_output=True)
    if check.returncode != 0:
        return None
    count = max(1, int(duration_s))
    proc = subprocess.Popen(
        [
            "sudo",
            "-n",
            "powermetrics",
            "--samplers",
            "cpu_power,gpu_power",
            "-i",
            "1000",
            "-n",
            str(count),
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
    )
    return proc


def parse_powermetrics_output(text):
    cpu_mw = [float(m) for m in re.findall(r"CPU Power:\s*([0-9.]+)\s*mW", text)]
    gpu_mw = [float(m) for m in re.findall(r"GPU Power:\s*([0-9.]+)\s*mW", text)]
    comb_mw = [float(m) for m in re.findall(r"Combined Power.*?:\s*([0-9.]+)\s*mW", text)]
    result = {}
    if cpu_mw:
        result["mean_cpu_power_w"] = round(sum(cpu_mw) / len(cpu_mw) / 1000.0, 3)
    if gpu_mw:
        result["mean_gpu_power_w"] = round(sum(gpu_mw) / len(gpu_mw) / 1000.0, 3)
    if comb_mw:
        result["mean_combined_power_w"] = round(sum(comb_mw) / len(comb_mw) / 1000.0, 3)
    return result or None


def run_benchmark(label, pipeline, required_any, target_names, duration, interval, use_powermetrics=False, json_out=None):
    t0, start_snap = snapshot(target_names)
    matched_required = sum(len(start_snap.get(n, {})) for n in required_any)
    if matched_required == 0:
        raise SystemExit(
            f"No peer-specific process running for '{label}' (expected at least one of {required_any}). "
            f"Start the target wallpaper app/extension first."
        )

    pm_proc = None
    if use_powermetrics:
        pm_proc = sample_powermetrics_watts(duration)
        if pm_proc is None:
            print("[NOTE] Non-interactive `sudo -n powermetrics` unavailable; recording process & decoder metrics without hardware watts.", flush=True)

    if pipeline == "system-wallpaper-extension":
        print(
            f"[NOTE] '{label}' uses the macOS system wallpaper pipeline; "
            f"aggregating {target_names} together so exited main-app state is not misread as zero overhead.",
            flush=True,
        )

    print(
        f"Target={label} ({pipeline}) | duration={duration}s | interval={interval}s",
        flush=True,
    )
    print(
        "elapsed_s   target_cpu%   VT_cpu%   WindowServer%   footprint_MiB   wakeups/s   disk_KiB",
        flush=True,
    )

    prev_t, prev_snap = t0, start_snap
    samples = []
    agg = {
        "target_cpu_sec": 0.0,
        "vt_cpu_sec": 0.0,
        "ws_cpu_sec": 0.0,
        "wakeups": 0.0,
        "disk_bytes": 0.0,
    }

    while prev_t - t0 < duration:
        sleep_s = min(interval, max(0.5, duration - (prev_t - t0)))
        time.sleep(sleep_s)
        now_t, cur_snap = snapshot(target_names)
        dt = max(1e-6, now_t - prev_t)

        t_cpu = sum(sum_delta(prev_snap[n], cur_snap[n], "cpu_sec") for n in target_names)
        vt_cpu = sum_delta(prev_snap["VTDecoderXPCService"], cur_snap["VTDecoderXPCService"], "cpu_sec")
        ws_cpu = sum_delta(prev_snap["WindowServer"], cur_snap["WindowServer"], "cpu_sec")
        wkups = sum(sum_delta(prev_snap[n], cur_snap[n], "wakeups") for n in target_names)
        disk = sum(sum_delta(prev_snap[n], cur_snap[n], "disk_write_bytes") for n in target_names)
        footprint_mib = sum(
            p["footprint_bytes"] for n in target_names for p in cur_snap[n].values()
        ) / 1048576.0

        agg["target_cpu_sec"] += t_cpu
        agg["vt_cpu_sec"] += vt_cpu
        agg["ws_cpu_sec"] += ws_cpu
        agg["wakeups"] += wkups
        agg["disk_bytes"] += disk

        row = {
            "elapsed_s": round(now_t - t0, 2),
            "target_cpu_pct": round(100.0 * t_cpu / dt, 3),
            "vt_cpu_pct": round(100.0 * vt_cpu / dt, 3),
            "windowserver_cpu_pct": round(100.0 * ws_cpu / dt, 3),
            "footprint_mib": round(footprint_mib, 2),
            "wakeups_per_s": round(wkups / dt, 2),
            "disk_write_kib": round(disk / 1024.0, 2),
        }
        samples.append(row)
        print(
            f"{row['elapsed_s']:9.1f}"
            f"{row['target_cpu_pct']:14.2f}"
            f"{row['vt_cpu_pct']:10.2f}"
            f"{row['windowserver_cpu_pct']:16.2f}"
            f"{row['footprint_mib']:16.2f}"
            f"{row['wakeups_per_s']:12.2f}"
            f"{row['disk_write_kib']:11.2f}",
            flush=True,
        )
        prev_t, prev_snap = now_t, cur_snap

    power_summary = None
    if pm_proc is not None:
        pm_out, _ = pm_proc.communicate(timeout=10)
        power_summary = parse_powermetrics_output(pm_out)

    total_dt = max(1e-6, prev_t - t0)
    end_footprint = samples[-1]["footprint_mib"] if samples else 0.0
    summary = {
        "target": label,
        "pipeline": pipeline,
        "processes": target_names,
        "duration_s": round(total_dt, 2),
        "mean_target_cpu_pct": round(100.0 * agg["target_cpu_sec"] / total_dt, 3),
        "mean_vt_cpu_pct": round(100.0 * agg["vt_cpu_sec"] / total_dt, 3),
        "mean_windowserver_cpu_pct": round(100.0 * agg["ws_cpu_sec"] / total_dt, 3),
        "end_footprint_mib": end_footprint,
        "mean_wakeups_per_s": round(agg["wakeups"] / total_dt, 2),
        "total_disk_write_kib": round(agg["disk_bytes"] / 1024.0, 2),
        "power": power_summary,
        "samples": samples,
    }

    print("-" * 88)
    power_str = f" | power={power_summary}" if power_summary else ""
    print(
        f"SUMMARY [{label}] "
        f"target_CPU={summary['mean_target_cpu_pct']:.3f}% | "
        f"VT_CPU={summary['mean_vt_cpu_pct']:.2f}% | "
        f"WindowServer={summary['mean_windowserver_cpu_pct']:.2f}% | "
        f"footprint={summary['end_footprint_mib']:.2f} MiB | "
        f"wakeups/s={summary['mean_wakeups_per_s']:.2f} | "
        f"disk={summary['total_disk_write_kib']:.2f} KiB{power_str}",
        flush=True,
    )

    if json_out:
        with open(json_out, "w", encoding="utf-8") as fp:
            json.dump(summary, fp, indent=2, ensure_ascii=False)
    return summary


def main():
    parser = argparse.ArgumentParser(description="Same-machine macOS video wallpaper benchmark harness.")
    parser.add_argument(
        "peer",
        nargs="?",
        default="mistwall",
        help=f"Named peer ({', '.join(TARGETS.keys())}) or custom label when --process is given.",
    )
    parser.add_argument("-d", "--duration", type=int, default=60, help="Total sampling seconds (default: 60)")
    parser.add_argument("-i", "--interval", type=int, default=10, help="Interval seconds (default: 10)")
    parser.add_argument("-p", "--process", action="append", help="Custom executable name(s) to aggregate")
    parser.add_argument("--system-pipeline", action="store_true", help="Include WallpaperAgent & extensions")
    parser.add_argument("--powermetrics", action="store_true", help="Sample CPU/GPU watts via non-interactive sudo powermetrics")
    parser.add_argument("--json", help="Optional output path for JSON summary report")
    args = parser.parse_args()

    if args.duration < 1 or args.interval < 1:
        parser.error("duration and interval must be positive integers")

    if args.process:
        required_any = list(args.process)
        procs = list(args.process)
        pipeline = "custom-overlay"
        if args.system_pipeline:
            pipeline = "system-wallpaper-extension"
            for daemon in ("WallpaperAgent", "WallpaperVideoExtension", "WallpaperExtension"):
                if daemon not in procs:
                    procs.append(daemon)
        run_benchmark(args.peer, pipeline, required_any, procs, args.duration, args.interval, args.powermetrics, args.json)
    else:
        key = args.peer.lower()
        if key not in TARGETS:
            parser.error(f"Unknown peer '{args.peer}'. Choose from {list(TARGETS.keys())} or pass --process.")
        spec = TARGETS[key]
        run_benchmark(
            key,
            spec["pipeline"],
            spec["required_any"],
            spec["processes"],
            args.duration,
            args.interval,
            args.powermetrics,
            args.json,
        )


if __name__ == "__main__":
    main()
