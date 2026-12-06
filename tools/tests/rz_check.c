/* RZ float check: spu_helpers.h's SPU_JOB_RZ native float ops against the exact reference (NOTES 32).
 * Build and run on an x86-64 host with FMA3 (Linux clang shown; any clang/gcc works):
 *   clang -O2 -mavx2 -mfma -msse4.1 -DSPU_JOB_RZ -w -Ideps/ps3recomp/runtime/spu -Ideps/ps3recomp/runtime \
 *         -Ideps/ps3recomp/include tools/tests/rz_check.c -o rz_check -lm && ./rz_check
 * Expect 0 mismatches for all six ops (30M random 4-lane vectors each, ~15 s). -DSPU_RZ_LEAN=0 checks the old
 * input-checking form (docs/NOTES.md 36). */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <x86intrin.h>
#include "spu_context.h"
#include "spu_helpers.h"
static uint64_t st = 88172645463325252ull;
static uint32_t rnd(void) { st ^= st << 13; st ^= st >> 7; st ^= st << 17; return (uint32_t)st; }
static uint32_t pick(uint32_t prev) {
    uint32_t k = rnd() % 12, s = rnd() & 0x80000000u;
    switch (k) {
    case 0: return rnd();                                            /* anything: specials, extended, denormals */
    case 1: return s | ((rnd() % 254 + 1) << 23) | (rnd() & 0x7FFFFF);   /* any normal */
    case 2: return s | ((rnd() % 40 + 107) << 23) | (rnd() & 0x7FFFFF);  /* game-ish magnitudes */
    case 3: { float f = (float)(int)(rnd() % 2001) - 1000.0f; uint32_t u; memcpy(&u, &f, 4); return u; }  /* integers, zero */
    case 4: return prev ^ 0x80000000u;                                 /* exact cancellation */
    case 5: return (prev ^ 0x80000000u) + (rnd() % 7) - 3;             /* near cancellation */
    case 6: return s | ((rnd() % 6 + 249) << 23) | (rnd() & 0x7FFFFF);  /* near overflow */
    case 7: return s | ((rnd() % 6 + 1) << 23) | (rnd() & 0x7FFFFF);    /* near underflow */
    case 8: return s | (rnd() & 0x7FFFFF);                              /* denormal / zero */
    case 10: return s | 0x7F800000u | ((rnd() & 1) ? (rnd() & 0x7FFFFF) : 0);   /* exponent 255 (extended / inf / NaN) */
    case 11: return (rnd() & 1) ? s : (s | (rnd() & 0xFF));             /* +-0 or a tiny denormal (DAZ partner) */
    default: return s | (127u << 23) | (rnd() & 0x7FFFFF);              /* [1,2) */
    }
}
int main(void) {
    _mm_setcsr((_mm_getcsr() & ~0x6000u) | 0x6000u | 0x8000u | 0x0040u);   /* RZ | FTZ | DAZ */
    const char* nm[6] = {"fa", "fs", "fm", "fma", "fms", "fnms"};
    long bad[6] = {0}, tot = 0;
    for (long it = 0; it < 30000000; it++) {
        u128 a, b, c; uint32_t prev = rnd();
        for (int i = 0; i < 4; i++) { a._u32[i] = pick(prev); b._u32[i] = pick(a._u32[i]); c._u32[i] = pick(b._u32[i]); prev = c._u32[i]; }
        /* products land near c sometimes: c = -(a*b) approx */
        if ((rnd() & 3) == 0) for (int i = 0; i < 4; i++) { float fa, fb; memcpy(&fa, &a._u32[i], 4); memcpy(&fb, &b._u32[i], 4); float p = -(fa * fb); memcpy(&c._u32[i], &p, 4); c._u32[i] += (rnd() % 5) - 2; }
        u128 r[6] = { spu_fa(a, b), spu_fs(a, b), spu_fm(a, b), spu_fma(a, b, c), spu_fms(a, b, c), spu_fnms(a, b, c) };
        u128 e[6] = { spu_fa_ref(a, b), spu_fs_ref(a, b), spu_fm_ref(a, b), spu_fma_ref(a, b, c), spu_fms_ref(a, b, c), spu_fnms_ref(a, b, c) };
        for (int k = 0; k < 6; k++) if (memcmp(&r[k], &e[k], 16)) {
            if (bad[k]++ < 4) { printf("MISMATCH %s:", nm[k]); for (int i = 0; i < 4; i++) printf(" [%08X %08X %08X -> %08X want %08X]", a._u32[i], b._u32[i], c._u32[i], r[k]._u32[i], e[k]._u32[i]); printf("\n"); } }
        tot++;
    }
    for (int k = 0; k < 6; k++) printf("%-5s %ld mismatches / %ld vectors\n", nm[k], bad[k], tot);
    return 0;
}
