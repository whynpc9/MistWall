#!/usr/bin/env python3
"""Sample the running wallpaper and shared macOS services. No interaction with desktop windows."""
import argparse
import collections
import subprocess
import time

def read():
    names = ('MistWall', 'VTDecoderXPCService', 'WindowServer')
    table = subprocess.check_output(['ps', '-axo', 'pid=,time=,rss=,comm='], text=True)
    groups = {k: {} for k in names}
    for row in table.splitlines():
        fields = row.split(None, 3)
        if len(fields) < 4:
            continue
        pid, cpu, size, path = fields
        name = path.rsplit('/', 1)[-1]
        if name in groups:
            seconds = 0
            for part in cpu.split(':'):
                seconds = 60 * seconds + float(part)
            groups[name][pid] = (seconds, int(size))
    if len(groups['MistWall']) != 1:
        raise RuntimeError('Expected a single MistWall process')
    return time.monotonic(), groups

def measure(duration):
    start, original = read()
    then, previous = start, original
    totals = collections.defaultdict(float)
    print('seconds   app%    VT-all%    WindowServer%   app-RSS-MiB', flush=True)
    while then - start < duration:
        time.sleep(min(10, duration - (then - start)))
        now, current = read()
        if original['MistWall'].keys() != current['MistWall'].keys():
            raise RuntimeError('MistWall was restarted')
        for name, entries in current.items():
            if entries.keys() != previous[name].keys():
                print('process set changed:', name, flush=True)
            delta = sum(cpu - previous[name].get(pid, (0, 0))[0] for pid, (cpu, _) in entries.items())
            totals[name] += delta
            if name == 'MistWall':
                print('%6.1f' % (now - start), end='')
            print('%11.2f' % (delta * 100 / (now - then)), end='')
        rss = next(iter(current['MistWall'].values()))[1]
        print('%13.1f' % (rss / 1024), flush=True)
        then, previous = now, current
    print('mean CPU', ' '.join('%s=%.2f%%' % (k, 100 * v / (then - start)) for k, v in totals.items()))

if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('duration', nargs='?', type=int, default=90)
    args = parser.parse_args()
    if args.duration < 1:
        parser.error('duration must be positive')
    measure(args.duration)
