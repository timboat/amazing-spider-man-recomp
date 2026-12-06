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
  resv-filter     (ppu_recomp.h) Demon's Souls fix 88: the lifted lwarx/ldarx store ctx->reserve_addr directly, so
                  the runtime could not know which lines any PPU thread ever reserved, and every SPU write to an
                  SPU-reserved line scanned every PPU context (ppu_resv_break_line). reserve_addr becomes a same-size
                  wrapper whose assignment marks a hashed line bitmap first, and PPU_RESV_ADDR_T switches on the
                  runtime's skip of lines no PPU thread ever reserved (ppu_loader.cpp). docs/NOTES.md 51.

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


RESV_TAG = '/* sm-patch:resv-filter */'
RESV_BLOCK = RESV_TAG + r'''
/* fix 88 (Demon's Souls): the lines any PPU thread has ever reserved, one bit per line, hashed. Same block as
 * runtime/ppu/ppu_context.h; g_ppu_resv_filter is defined in runtime/spu/spu_coherency.c. */
#ifndef PPU_RESV_FILTER_WORDS
#define PPU_RESV_FILTER_WORDS 1024
#ifdef __cplusplus
extern "C" uint64_t g_ppu_resv_filter[PPU_RESV_FILTER_WORDS];
#else
extern uint64_t g_ppu_resv_filter[PPU_RESV_FILTER_WORDS];
#endif
static inline void ppu_resv_filter_mark(uint64_t ea)
{
    const uint32_t h = (uint32_t)(ea >> 7) & (PPU_RESV_FILTER_WORDS * 64 - 1);
    uint64_t* w = &g_ppu_resv_filter[h >> 6];
    const uint64_t m = 1ull << (h & 63);
    if (!(__atomic_load_n(w, __ATOMIC_ACQUIRE) & m)) __atomic_fetch_or(w, m, __ATOMIC_SEQ_CST);
}
static inline int ppu_resv_filter_test(uint32_t ea)
{
    const uint32_t h = (ea >> 7) & (PPU_RESV_FILTER_WORDS * 64 - 1);
    return (int)((__atomic_load_n(&g_ppu_resv_filter[h >> 6], __ATOMIC_ACQUIRE) >> (h & 63)) & 1);
}
#endif
#ifdef __cplusplus
/* reserve_addr in the lifted code: the same size and layout as the runtime's uint64_t; assigning a reservation
 * marks g_ppu_resv_filter first (x86 keeps the two stores in order, so a scan that sees the bit clear could not
 * have seen the reservation either). */
struct ppu_resv_addr {
    uint64_t v;
    operator uint64_t() const { return v; }
    ppu_resv_addr& operator=(uint64_t a) { if (a) ppu_resv_filter_mark(a); v = a; return *this; }
};
#define PPU_RESV_ADDR_T ppu_resv_addr
#else
#define PPU_RESV_ADDR_T uint64_t
#endif
'''
RESV_FIELD = '    uint64_t reserve_addr;  /* lwarx/stwcx. reservation address */'


def patch_resv(d):
    h = os.path.join(d, 'ppu_recomp.h')
    src = open(h).read()
    if RESV_TAG in src:
        print('patch_lifted: resv-filter already applied')
        return
    if src.count(RESV_FIELD) != 1 or src.count('typedef struct ppu_context {') != 1:
        raise SystemExit('patch_lifted: resv-filter: ppu_recomp.h layout changed -- not patched')
    src = src.replace('typedef struct ppu_context {', RESV_BLOCK + 'typedef struct ppu_context {', 1)
    src = src.replace(RESV_FIELD, '    PPU_RESV_ADDR_T reserve_addr;  /* lwarx/stwcx. reservation address (resv-filter) */', 1)
    open(h, 'w').write(src)
    print('patch_lifted: resv-filter -> ppu_recomp.h')


def main():
    d = sys.argv[1] if len(sys.argv) > 1 else 'port/recompiled'
    patch_resv(d)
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
