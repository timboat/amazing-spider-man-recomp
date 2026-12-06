/* Generate-controls check: the SSE cbd/chd/cdd/cbx/chx/cdx in spu_helpers.h against the _pos references,
 * for every low-5-bit base with every i7 (-64..63) and with wrapping/random high bits (docs/NOTES.md 37).
 *   clang -O2 -mavx2 -msse4.1 -w -Ideps/ps3recomp/runtime/spu -Ideps/ps3recomp/runtime \
 *         -Ideps/ps3recomp/include tools/tests/ctl_check.c -o ctl_check && ./ctl_check
 * Expect 0 mismatches. */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include "spu_context.h"
#include "spu_helpers.h"
static uint64_t st = 88172645463325252ull;
static uint32_t rnd(void) { st ^= st << 13; st ^= st >> 7; st ^= st << 17; return (uint32_t)st; }
static long bad, n;
static void eq(const char* w, u128 x, u128 y, uint32_t a, uint32_t b) {
    n++;
    if (memcmp(&x, &y, 16)) { if (bad++ < 10) printf("%s mismatch a=%08X b=%08X\n", w, a, b); }
}
int main(void) {
#if !SPU_X86
    puts("SPU_X86 is off: nothing to check"); return 1;
#endif
    for (int it = 0; it < 200000; it++) {
        uint32_t hi = it < 64 ? (it < 32 ? 0 : 0xFFFFFFE0u) : (rnd() & ~0x1Fu);
        for (uint32_t lo = 0; lo < 32; lo++) {
            uint32_t a = hi | lo; u128 A; memset(&A, 0, 16); A._u32[0] = a; A._u32[1] = rnd();
            for (int i7 = -64; i7 < 64; i7 += (it < 64 ? 1 : 37)) {
                uint32_t pos = a + (uint32_t)i7;
                eq("cbd", spu_cbd(A, i7), spu_cbd_pos((int)(pos & 0xF)), a, (uint32_t)i7);
                eq("chd", spu_chd(A, i7), spu_chd_pos((int)(pos & 0xF)), a, (uint32_t)i7);
                eq("cdd", spu_cdd(A, i7), spu_cdd_pos((int)(pos & 0xF)), a, (uint32_t)i7);
            }
            u128 B; memset(&B, 0, 16); B._u32[0] = rnd(); B._u32[2] = rnd();
            uint32_t pos = a + B._u32[0];
            eq("cbx", spu_cbx(A, B), spu_cbd_pos((int)(pos & 0xF)), a, B._u32[0]);
            eq("chx", spu_chx(A, B), spu_chd_pos((int)(pos & 0xF)), a, B._u32[0]);
            eq("cdx", spu_cdx(A, B), spu_cdd_pos((int)(pos & 0xF)), a, B._u32[0]);
        }
    }
    printf("%ld checks, %ld mismatches\n", n, bad);
    return bad != 0;
}
