# The Amazing Spider-Man (PS3, BLUS-30828) — ps3recomp port: scoping plan

Scoped 2026-11-15. Same method as the Demon's Souls port (docs/NOTES.md). Repository:
**timboat/amazing-spider-man-recomp** (bring your own disc; no game data, keys, EBOOT, lifted code or assets are
ever committed).

## 1. The dump

| | |
|---|---|
| Source | The developer's own disc dump (`.iso`, 7.46 GB) |
| Verified | ISO CRC32 **d1544be2** = redump.org/disc/29547 (BD-25, v1.00, barcode 0 47875 84347 9) → a bit-perfect dump |
| Title | **BLUS30828**, USA, APP_VER 01.00, category DG (disc game), En/Fr/Es (voice En/Fr) |
| Encryption | Redump-style **encrypted** image: 3 plain regions `(0–1471) (3509344–3510911) (3511296–3642399)`, everything else AES-128-CBC with the disc key (IV = sector number). Setup takes your own disc key (same flow as DS SETUP). **Local only, never commit.** |
| Contents | 454 files, 5.9 GiB game data: 322 `.PKZ` + level `.PK*` (magic `BA BE B1 B0`, 32 KB chunked/compressed), 15 CRI `.USM` movies (`CRID`), `STREAMS2.DAT` (40 MB, high entropy: probably packed Wwise audio), TROPHY.TRP, PS3_UPDATE. ISO9660 names are truncated (Joliet/UDF has the full names; DS's `udf_rename.py` applies). |
| PARAM.SFO | PS3_SYSTEM_VER **04.11**, RESOLUTION **21** = 480p + 720p + 480p-wide (**no 1080p**), SOUND_FORMAT 775 (LPCM 2/5.1/7.1 + Dolby + DTS) |
| Work files | `work\` (local, never committed) = EBOOT.BIN, EBOOT.elf, `out/` (loader JSON, imports, strings, missing list), `spu/images`, `recompiled/` (test lift, 440 MB) |

## 2. EBOOT

- SELF v2, **key_rev 0x19**, type APP, auth_id 0x1010000001000003, not NPDRM.
- **Our own `tools/decrypt_self.py` decrypts it** with the existing `%LOCALAPPDATA%\demons-souls-recomp\keys\self_keys.txt` (from `fetch_keys.py`). No RPCS3 or firmware needed. ELF sha256 `8ae95e15…`, 19,068,176 bytes.
- **No SPRX** on the disc: everything is in the EBOOT and firmware modules.
- ELF: entry OPD 0x11D6B20. Section headers are present (31, unnamed). `.text` runs **0x10200–0x1080DD8 (16.4 MB)**, rodata to 0x11CDC68, data/bss at 0x11D0000 (memsz 4.1 MB).

## 3. What a ps3recomp port needs

### PPU (test lift done with DS's patched ps3recomp, `--code-end 0x1080dd8 --chunks 64`)
- 16,493 OPD descriptors → **38,186 lifted functions** (incl. 6,935 tail-entry wrappers), 56 jump-table dispatchers / 543 cases. 47 s, 440 MB, 64 chunks.
- That is **~40% of Demon's Souls** (94k functions), so builds and debugging will be lighter.
- Unhandled words:
  - **541× the identical `op31_x1023 r27,r31,r31`**, sitting in prologues and epilogues. It's a per-function marker (a hot-patch or profiler slot). Treat it as a NOP in the lifter, after a quick check of what the PS3 does with it (RPCS3 runs the game, so it's harmless there).
  - 46× `vmx_x531` plus a few others are inline data (`00010203` vperm tables). 8,264 `.word`s are data in code.
  - Effectively 0 real unhandled instructions, as with DS.

### SPU
- **1 embedded SPU ELF** (140 KB): **CRI Sofdec MPV/DCT video decoder** (SPURS task, builds of Jan 2012). Lift it like DS's 12 ELFs.
- The game also uses **SPURS JobChains** (`cellSpursCreateJobChainWithAttribute`, `RunJobChain`, `JobGuard*`) and tasksets. Job binaries have no ELF header, so they're found at runtime: DS's `SPU_DUMP_MISS` dump plus `tools/lift_spurs_jobs.py`, with the SPU interpreter as fallback.
- Strings show **Edge LZO1X inflate** tasks. Wwise on PS3 may also run SPU voice decoding.
- Total SPU load looks much lighter than DS (no Havok, no FFX particles).

### Engine / middleware (from strings)
- Beenox **"Goliath"** engine (`y:/Goliath/...`). DemonWare (online). **Wwise** (`AK::BankManager/EventManager/IOThread`). **CRI Movie 3.07** (CriMvEasyPlayer, decodes on PPU+SPU). Edge LZO. FXAA in the post shaders (`fFXAARcpFrame`).
- **No Havok, no PhysX, no Scaleform, no Bink.**
- Dev tools are compiled in: DebugMenu, DebugConsole, DebugTimeScaler, FrameByFrameManager, TimeScaleManager, CollisionTester, DrawDebugManager. These will be very useful for debugging and testing.

### Imports: 282 across 23 libraries; about 95% already implemented by our ps3recomp
Libraries: cellSysutil 31, sceNp 31, cellSpurs 28, cellGcmSys 25, sys_net 22, sys_fs 20, sysPrxForUser 20, libgem 14, cellHttp 14, cellCamera 13, cellAudio 12, sceNpTrophy 10, sys_io 7, cellJpgDec 7, cellJpgEnc 7, cellNetCtl 5, cellGame 4, sceNpCommerce2 3, cellSync 3, cellSysmodule 2, cellSysutilAvconfExt 2, cellUserInfo 1, cellHttpUtil 1.

**Not needed, unlike DS:** cellSail, cellVdec/Adec/Atrac/Pamf, cellResc, cellFiber. CRI and Wwise do movies and audio in game code, so the DS movie/atrac work isn't needed.

**Truly missing (about 20, all small):**
- cellAudio: `cellAudioSetNotifyEventQueueEx` and `cellAudioRemoveNotifyEventQueueEx`. The plain versions exist, so these are a few lines each.
- `_cellGcmFunc15`.
- libgem (PS Move): `cellGemSetRumble`, `cellGemPrepareCamera`, `cellGemForceRGB`, `cellGemInvalidateCalibration`. Report "no Move", as cellGem already does.
- `cellCameraGetBufferInfoEx` (return "no camera").
- `cellOskDialogSetKeyLayoutOption`, `cellSaveDataFixedDelete`.
- 6 unnamed cellJpgEnc NIDs (photo/screenshot), 4 unnamed cellHttp NIDs, 1 cellSysutil, 1 AvconfExt, 1 cellSpurs.
- sceNp score/lookup/commerce async calls (offline stubs).

The full list (from the HLE NID table) is in `work/out/missing_hle.txt`. Thread, fs-aio, tls, gcm-init and net entries on that list are false alarms: the runtime registers them directly.

### Renderer (RSX)
- Classic libgcm: tiles, zcull, `cellGcmSetFlipMode`, VBlank handler, `_cellGcmSetFlipCommandWithWaitLabel`, `cellVideoOutSetGamma`, no cellResc. This is the same surface DS exercises, so the D3D12, Vulkan and Metal backends apply as-is.
- New shader programs and texture formats will need the usual round of FP-decompiler, format and surface fixes (as DS fixes 21–27, 35, 38, 64, 70).
- Native **720p**, FXAA, deferred-ish lighting (GlowManager, LightManager, CubeMap). Open-world Manhattan streams PKZ packages (PackageStreamingUI): expect streaming and new-area shader stutter like DS fixes 62–63; the async shader compiles and the shader cache carry over.

### Frame rate / timestep (the 60+ fps goal)
- No `1/30` or `1/60` constant in rodata, plus a TimeScaleManager. That points to a **measured variable delta time**. The official PC version of this engine runs at 60+, which is a strong sign the engine supports it.
- But `30.0f` appears 24 times and `60.0f` 7 times. Audit these for per-frame-tuned logic, like DS fix 95 (dash at half speed above 150 fps).
- Expected PS3 behaviour: a 30 fps cap via flip mode or vblank wait. Find the frame-limit flip interval (like DS's DES_60FPS / fix 28) and the dt clamp.
- Check the physics, web-swing, animation and cutscene code paths at 60/120/144 (DS fix 80: remo cutscene camera key blend).

### Resolution (the high-res goal)
- PS3 build is 720p only (RESOLUTION=21). The runtime's internal resolution scale (DS fix 74, fractional scale fix 108) and window-sized letterboxed output apply.
- Watch for: hard-coded 1280×720 surfaces (one `1280.0f` and one `1920.0f` in rodata), FXAA `RcpFrame` constants (must follow the scaled size), half/quarter-res post buffers, and 16:9 HUD layout on ultrawide.

## 4. Risks
1. **Marker opcode**: if `op31_x1023 r27,r31,r31` is not a no-op (e.g. a trap the game relies on), prologues need a handler. Small, but the first thing to confirm.
2. **Runtime-discovered SPU jobs** (Edge LZO, possibly Wwise and engine jobs). Each new job means dump → lift → rebuild, and nothing plays until the decompression jobs run. The DS pipeline handles this.
3. **CRI Sofdec on SPU**: the lifted task should work. Fallbacks: skip movies, or decode USM (MPEG-2 video + ADX/HCA audio) with ffmpeg in an HLE hook.
4. **Timestep**: 30-tuned constants could break web-swinging, physics or AI above 30 fps. Mitigation: audit plus a fixed-step mode in the launcher (30/60/unlimited, as DS does).
5. **Open-world streaming performance** on Steam Deck and Mac (the Deck already found DS loads slow). Mitigation: async I/O and PKZ decompress caching.
6. **Online/DemonWare, PS Move, camera**: stub them offline. Nothing in single-player should need them.
7. **Bring your own disc**: never ship data, keys, the EBOOT or lifted code; setup builds everything from your disc, as DS does.
8. **Toolchain coupling**: DS's `iso_extract.py` hard-codes DS's plain region (`HEAD = 17632`). This disc's region is 1471. Generalise it to read sector 0 (scratchpad `asm_iso.py` already does).

## 5. What carries over from Demon's Souls

| Piece | Carry-over |
|---|---|
| ps3recomp + `patches/ps3recomp-local.patch` (runtime, HLE libs, SPU lifter/interpreter, SPURS) | **~100%**, game-agnostic. Fork it as a shared base so fixes flow both ways. |
| RSX backends: D3D12 (Windows), **Vulkan (native Linux)**, **Metal (macOS arm64)**, shader decompilers, texture packs, res scale, present pacing, vblank lock, shader cache | **~100%**. Expect new-game fixes, not rewrites. This is why Mac and Linux releases are realistic early. |
| Perf tooling (perf log, `perf_report.py`, stutter recorder, LD_VIDEO capture), spu_miss → `lift_spurs_jobs.py` | 100% |
| `decrypt_self.py`, `fetch_keys.py` (key path is named `demons-souls-recomp`; make it shared or per-game) | 100% (already decrypts this EBOOT) |
| SETUP pipeline (portable Python/Git/LLVM+xwin, patch_sync, update.py, VC++ fallback, netcert) | ~80%: parametrise title ID, Redump CRC/page, plain regions, file names |
| Launcher (`project/launcher`) | ~70%: same settings model (fps, res scale, fullscreen, keys). New branding; drop DS-only items (boss rush, remaster). |
| Linux kit (clang-cl + xwin cross build, AppImage/Proton) and native Linux/macOS builds, release workflows (3 per-platform ZIPs) | ~90% |
| DS-specific code (`project/main.cpp` hooks, boss rush, souls_formats/dcx/flver, kbm icons, FMG rewrites) | 0%. The *methods* carry over (step hooks, input remap, icon swap). |

## 6. Priority order (Mac and Linux releases first)

Develop and debug on this Windows PC: all the tooling, fast builds and the D3D12 debug path are here. Keep the Linux (Vulkan) and macOS (Metal) builds compiling from day 1, so the first public builds can be Linux and Mac.

1. **Repo + setup skeleton.** Repo created today.
   - Generic ISO extract (sector-0 regions), disc-key step, EBOOT decrypt, lift with `--code-end 0x1080dd8`.
   - Shared ps3recomp base, per-game project template.
2. **Boot to title (Windows).**
   - Marker-opcode handler; the ~20 missing HLE stubs.
   - SPURS job discovery loop (dump → lift).
   - Lift the CRI SPU task; Activision/Beenox intros play (or skip).
3. **In-game, correct rendering.**
   - Through the apartment/tutorial and into free-roam Manhattan.
   - Renderer fixes (FP/VP decompiler, surfaces, formats) on D3D12, checked on Vulkan.
4. **Linux + macOS bring-up.**
   - Native Vulkan on Linux/Deck, Metal on your M2 Pro.
   - First pre-releases: Linux AppImage/ZIP and macOS ZIP. Windows ZIP alongside, at lower priority, since an official PC version exists.
5. **High fps.** 60 then unlimited:
   - Find the flip interval and dt clamp.
   - Audit the `30.0f` users; check swing/physics/cutscenes.
   - Launcher 30/60/unlimited.
6. **High resolution.** Internal res scale 1.5×/2×/4K, scale-aware FXAA/post, ultrawide HUD check.
7. **Performance pass.** Streaming stutter, shader cache, Deck/Mac tuning; then a public decision (legal).
8. **Later ports** (Android via the DS Android plan; others). Only after 1–7, since they reuse the Vulkan path.

Size estimate: the PPU code is ~40% of DS, the SPU work is much smaller, and there's no movie/atrac HLE work. With DS's runtime fixes already in place, boot-to-title should be faster than DS's ~1 week. The open-world streaming and timestep audit are the unknowns.
