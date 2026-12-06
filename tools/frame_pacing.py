#!/usr/bin/env python3
"""Frame pacing report from an LD_PRESENT_LOG file (docs/NOTES.md 34).

Run the game with  LD_PRESENT_LOG=<file> LD_PRESENT_LOG_FROM=<s> LD_PRESENT_LOG_SECS=<s>  and pass the file here.
The log has '# <us> <event> ...' lines on one microsecond clock: flipreq (the game asked to flip), flipexec (the FIFO
drain reached the flip), fdone (the flip completed and the game may go on). Per frame k:
  P = fdone[k] - fdone[k-1]      the period the game saw
  U = flipexec[k] - fdone[k-1]   the work: CPU/SPU (flipreq - previous fdone) plus the RSX tail (flipexec - flipreq)
  Q = fdone[k] - flipexec[k]     the wait for completion (the vblank tick in VSYNC mode)
and how many frames would fit in one 60 Hz refresh without the wait.
Usage: frame_pacing.py <plog>
"""
import statistics
import sys


def main():
    ev = []
    for line in open(sys.argv[1], errors='replace'):
        p = line.split()
        if len(p) >= 3 and p[0] == '#':
            try:
                ev.append((int(p[1]), p[2], p[3:]))
            except ValueError:
                pass
    frames = []
    last_done = None
    req = ex = None
    for t, kind, rest in ev:
        if kind == 'flipreq':
            if rest[1:2] and rest[1] != '1':
                continue                       # only flips that go through the FIFO marker
            req = t
        elif kind == 'flipexec':
            ex = t
        elif kind == 'fdone':
            if last_done is not None and req is not None and ex is not None and last_done <= req <= ex <= t:
                frames.append((t - last_done, ex - last_done, t - ex, req - last_done, ex - req))
            last_done, req, ex = t, None, None
    if not frames:
        print('no complete frames (need flipreq/flipexec/fdone lines)')
        return
    ms = lambda v: v / 1000.0
    P = [ms(f[0]) for f in frames]; U = [ms(f[1]) for f in frames]; Q = [ms(f[2]) for f in frames]
    C = [ms(f[3]) for f in frames]; X = [ms(f[4]) for f in frames]
    print('%d frames' % len(frames))
    for name, v in (('P period', P), ('U work', U), ('  CPU/SPU', C), ('  RSX tail', X), ('Q wait', Q)):
        print('%-10s mean %6.2f ms  median %6.2f  p90 %6.2f' % (name, statistics.mean(v), statistics.median(v),
                                                                 sorted(v)[int(len(v) * 0.9)]))
    print('fps now (1000/mean P): %.1f' % (1000.0 / statistics.mean(P)))
    capped = [max(u, 1000.0 / 60) for u in U]
    print('fps if the wait were gone (work only, 60 cap): %.1f' % (len(capped) * 1000.0 / sum(capped)))
    bins = [(0, 16.7), (16.7, 20), (20, 25), (25, 33.3), (33.3, 1e9)]
    print('work time histogram: ' + '  '.join('%s-%s: %d' % (int(a), 'inf' if b > 1e8 else int(b),
                                                              sum(1 for u in U if a <= u < b)) for a, b in bins))


if __name__ == '__main__':
    main()
