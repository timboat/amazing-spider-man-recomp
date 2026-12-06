#!/usr/bin/env python3
"""Title patches applied to the lifted PPU sources (port/recompiled) after lifting -- by pattern, so no lifted
(game) code lives in this repo. Idempotent: run before every build (tools/build_linux.sh does).

Patches
  vsync-interval  The frame loop's limiter (guest 0x004245B8..0x004245F0) waits until the vblank count since the
                  last frame reaches a per-mode interval read from obj+0x14C78: 1 in menus (60 fps), 2 in gameplay
                  (30 fps). The engine advances game time by real elapsed time (scripted events land at the same
                  wall-clock moments at either rate -- docs/NOTES.md 33), so gameplay may run at interval 1.
                  Runtime knob SM_VSYNC_INTERVAL=<n>: clamp the interval to n (default 1 = unlocked);
                  0 = the game's own value (30 fps gameplay).

Usage: patch_lifted.py <recompiled dir>
"""
import glob
import os
import re
import sys

TAG = '/* sm-patch:vsync-interval */'
LOAD = 'ctx->gpr[3] = vm_read32((ctx->gpr[30] + ctx->gpr[3]));'
CLAMP = (' ' + TAG + ' { static int _vi = -1; if (_vi < 0) { const char* _e = getenv("SM_VSYNC_INTERVAL");'
         ' _vi = _e ? atoi(_e) : 1; } if (_vi > 0 && (uint32_t)ctx->gpr[3] > (uint32_t)_vi)'
         ' ctx->gpr[3] = (uint32_t)_vi; }')


def patch_vsync(src):
    """In the function holding the limiter loop (label loc_004245D0), clamp the two loads of obj+0x14C78."""
    if TAG in src:
        return src, 0
    m = re.search(r'^loc_004245D0:$', src, re.M)
    if not m:
        return src, 0
    # the enclosing function: from the last 'void func_' before the label to the next one after
    start = src.rfind('\nvoid func_', 0, m.start())
    end = src.find('\nvoid func_', m.end())
    body = src[start:end]
    lines = body.split('\n')
    n = 0
    for i in range(1, len(lines)):
        if lines[i].strip() == LOAD and any(l.strip() == 'ctx->gpr[3] = ctx->gpr[3] | 0x4C78;' for l in lines[max(0, i - 3):i]):
            lines[i] += CLAMP
            n += 1
    if n != 2:
        raise SystemExit('patch_lifted: vsync-interval: expected 2 limiter loads, found %d -- not patched' % n)
    return src[:start] + '\n'.join(lines) + src[end:], n


def main():
    d = sys.argv[1] if len(sys.argv) > 1 else 'port/recompiled'
    done = 0
    for f in sorted(glob.glob(os.path.join(d, 'ppu_recomp_*.cpp'))):
        src = open(f).read()
        if 'loc_004245D0:' not in src:
            continue
        if TAG in src:
            print('patch_lifted: vsync-interval already applied (%s)' % os.path.basename(f))
            return
        out, n = patch_vsync(src)
        if n:
            if '#include <stdlib.h>' not in out:
                out = '#include <stdlib.h>\n' + out
            open(f, 'w').write(out)
            print('patch_lifted: vsync-interval -> %s' % os.path.basename(f))
            done += 1
    if not done:
        raise SystemExit('patch_lifted: vsync-interval: limiter (loc_004245D0) not found')


if __name__ == '__main__':
    main()
