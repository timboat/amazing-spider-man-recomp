# The Amazing Spider-Man (BLUS-30828) — port notes

Development log, in the style of the Demon's Souls port's NOTES.md. Plan and scoping: [PLAN.md](PLAN.md).

## ⚠ Power warning (main PC: 7950X3D + RTX 4090)

On 2026-11-15 this port cut the main PC's power **three times** (PSU protection, Kernel-Power 41), the same fault as
Demon's Souls fix 203. The third cut happened **within the first second of launch**, even with `LD_GPU_WARM=2` and the
DS fix-207 boot warming compiled in. The logs were 0 bytes, so it died before the first GPU report. The user halted all
Spider-Man runs on that PC.

- Do **not** run the game on the 4090 PC unless the user says so and a safeguard is agreed: headless
  (`PS3_RSX_NULL=1`) or a lowered GPU power limit (`nvidia-smi -pl ...`, admin).
- On any PC, `tools/run_dev.sh` keeps `LD_GPU_WARM=2 LD_GPU_TS=1` on. It stops the run if the first one-second
  `[live-draw] gpu ...` line shows under 500 ms of warm work, or if no such line appears within 4 s. It cannot act
  inside the first second.
- After a cut, check for truncated or zeroed files (build folder, `port/`, `hdd1/`) before trusting anything.

## Rebuild from your own disc (any PC)

You need: your own dump of the disc (Redump ISO, CRC32 `d1544be2`) and its disc key (a `.dkey` from your dump, or the
"Disc Key" on the Redump page for your disc). Also Python 3 with `cryptography`, Visual Studio 2022 C++ tools,
LLVM (clang-cl / lld-link), CMake and Ninja. The key and everything extracted stay local; `.gitignore` covers them.

```bash
# 0. runtime: ps3recomp at the Demon's Souls base + DS's patch + this port's patch
git clone https://github.com/sp00nznet/ps3recomp deps/ps3recomp
git -C deps/ps3recomp checkout 4e8f3ca
git -C deps/ps3recomp apply --whitespace=nowarn ../../patches/ps3recomp-local.patch
git -C deps/ps3recomp apply --whitespace=nowarn ../../patches/spiderman-runtime.patch
# 1. game files (encrypted Redump image: AES-128-CBC per sector, IV = sector number), then the real UDF names
python tools/iso_extract.py "<your>.iso" get game --key <32 hex digits> --all
python tools/udf_rename.py "<your>.iso" game
# 2. EBOOT: SELF -> ELF (key rev 0x19); fetch_keys writes self_keys.txt from RPCS3's public key table
python tools/fetch_keys.py
python tools/decrypt_self.py game/PS3_GAME/USRDIR/EBOOT.BIN -o port/EBOOT.elf --keys "$LOCALAPPDATA/demons-souls-recomp/keys/self_keys.txt"
cp port/EBOOT.elf game/PS3_GAME/USRDIR/EBOOT.elf      # sha256 8ae95e15...
# 3. lift (run from port/; ~50 s, 440 MB)
R=../deps/ps3recomp/tools
python $R/ppu_loader.py EBOOT.elf -o out/
python $R/ppu_lifter.py EBOOT.elf --functions out/EBOOT.functions.json --hle-stubs out/EBOOT.imports.json \
       --output recompiled/ --code-end 0x1080dd8 --chunks 64
python $R/extract_spu_images.py EBOOT.elf --output spu/images
python $R/build_spu_workloads.py --images spu/images --lifted spu --out spu/spu_workloads.c --constructor
# 4. build (port/build) and run (see the power warning first)
cmd /c build.bat          # ninja from PATH; on this PC the DS .venv's Scripts dir supplies it
bash tools/run_dev.sh 30  # logs/run_out.txt, logs/run_err.txt
# 5. SPURS jobs: the first runs dump unknown job binaries to port/spu_miss; lift them and rebuild
python tools/lift_spurs_jobs.py deps/ps3recomp port/spu_miss port/spu && cmd /c build.bat
```

## Findings so far (2026-11-15)

1. **Lift:** 38,186 functions. The 541 "unhandled" `op31_x1023 r27,r31,r31` words are **data**: `7F7FFFFF 3F800000`
   = FLT_MAX, 1.0f literal pools between functions after `blr`. No handler is needed. Other TODOs are `.word`
   data and vperm tables.
2. **Missing HLE:** `cellAudioSetNotifyEventQueueEx` / `RemoveNotifyEventQueueEx` added as wrappers
   (`patches/spiderman-runtime.patch`). Other unregistered NIDs fall back to faked CELL_OK, which is fine at boot so
   far (0x42B23552 sys_prx_register_library, 0xE7FA820B, 0xFAA275A4).
3. **hdd1:** the game opens `/dev_hdd1/cache/BLUS30828/CachedPak*.cache` O_CREAT. It needs `PS3_HDD1_ROOT` so that
   SysCacheMount creates the host directory.
4. **SPURS job-chain events:** `SPURS_JC_EVENTS=0`, as DS does. The runtime's synthetic "chain done" event went to
   every attached queue. Queues 1–3 belong to the StreamManager threads (SPURS ports 16–18).
5. **Boot stall = SPURS jobs never ran.** The log said `[spurs-job] dispatch MISS`. The interpreter fallback
   does not cover jobs, so the chains marked them done unrun. The DVD stream manager then waited forever on queue 3
   (port 18) after the first 32 KB of `Main.pkz`. Fix: dump, then `lift_spurs_jobs.py`. Lifted so far:
   - `97D7DA660BB1D721` (2960 B, StreamingMemCop job 0)
   - `1744C81F428BDBC3` (768 B, sends the port event)
   - `054414E2CCD626FF` (1040 B, Wwise "Ak")
   - `64D9D14299A2B7AB` (272 B, Wwise, sends event)

   After lifting, the jobs send their events (`SPU_EVT_LOG`: img 102 → port 23). The next run reached a **new 29,792 B
   job `E812FA902C8AEB4D`** (probably the decompressor). It was dumped in the run that lost power, so it's parked in
   `port/spu_miss_suspect/`. Re-dump it before lifting.
6. **Threads at the stall** (for orientation): MAIN polls with usleep in `func_00124850`. "Package L:/Main.pak
   loading" waits on an event flag in `func_00083664`. "StreamManager - DVD" waits on queue 3 in `func_000AEE18`.

## Linux PC (Bazzite + distrobox, RTX 3070), 2026-11-16

The Windows build is cross-compiled on Linux and run through Proton, like Demon's Souls' Linux kit:

```bash
tools/build_linux.sh            # clang-cl + lld-link + xwin CRT/SDK (deps/xwin; a symlink to DS's works)
tools/run_proton.sh 90          # umu/UMU-Proton, prefix in wineprefix/, logs/run_out.txt + run_err.txt
tools/job_loop.sh 6 90          # run -> lift dumped SPURS jobs -> rebuild, until no new jobs
```

The power guard passes on this PC (first gpu line warm about 900 ms). Python with `cryptography`, cmake and ninja
came from the DS checkout's .venv.

7. **All SPURS jobs lifted:** the 4 known ones plus `E812FA902C8AEB4D` (29,792 B, **zlib inflate**: it has zlib's
   messages and tables), `75EA36F1DF815C43` (1040 B) and `1C36B2721E0D3843` (272 B). A run then dumps no new jobs.
   The inflate job's output was checked byte for byte against host zlib for Main.pkz chunk 1: identical
   (`SPU_JOB_MEMDUMP=<fp>:<n>:<start>:<len>` dumps guest memory after a job; see spu_workload.c).
   PKZ format: 32 KB chunks, each its own zlib stream without a final block; outputs concatenate.
8. **VBlank handler OPD 0x011DB1B0 (code 0x426600) is wiped later in the run** (see 9), so every vblank
   delivery logged "OPD -> code 0 not registered". cellGcmSys now pins {code, toc} of the vblank and flip handlers
   in ppu_guest_call's OPD fixup table when they are registered (`gcm_pin_handler_opd`), and logs the first time
   it finds one zeroed.
9. **Current boot blocker: Streams2.dat parse overflows a 32-entry array, a runaway quicksort follows.**
   Window up, 60 fps presents, zero draw packets. Chain (found with `PPU_GUARD_EA`):
   - "Package L:/Main.pak loading" thread (tid 27): `func_000F6924(obj=0x012D9C20, "L:/Streams2.dat")` opens
     the file, reads two 12-byte chunk headers (`A8D44`, `A8E30`), then `func_000F6714` reads `[hdr2+8] >> 2`
     words into the array at obj+0x10 (capacity 32: obj+0x90 is the next field). The header words are random
     looking (`41385521 BDA9FEF5 FD9A79E9 ...`), so the count is huge. It writes 0x53EC bytes, through
     0x012DF000..0x012E43EC, over the static app object at 0x012DBA00 (its 16 KB inline buffer, then fields
     +0x4008..+0x4290).
   - `func_0002621C` later sorts the list at app+0x425C with `func_00FF3390` (std::sort, 16-byte entries).
     The count at app+0x4260 is now about 0x0F5FCA81, so the loader thread sorts for minutes. Its swaps wrap
     the 32-bit address space and zero `.opd` (0x011DB000..), including the vblank handler (8).
   - Our extracted Streams2.dat (LBA 852623, an encrypted region, decrypted with the same key that decrypts
     Main.pkz correctly) has entropy 7.9 from its first byte, with no readable chunk IDs. The game reads it
     sequentially and with no check, so either (a) the game unscrambles it in a layer the port skips (the first
     32 KB is read into 0x14D50B80, then copied unchanged into the stream buffer 0x14DC0C00), or (b) this file
     differs from what the game expects. **Next: find what reads/copies 0x14D50B80 -> 0x14DC0C00 (stream vtable
     0x010C7620, refill +0xC = 0x011D71C8) and whether a decrypt/XOR step sits there; compare with RPCS3's run of the
     same disc if one is at hand.**

10. **Main.pak stalled after chunk 1: `cellSpursAddUrgentCommand` was missing** (NID 0x17001000; it faked
    CELL_OK). The "StreamingDecomp" chain is `[JOB inflate][NEXT]` -> `[SYNC][FLUSH][JOB send-event][GUARD 0x12303100]`.
    For every later chunk the "StreamManager - Decompression" thread does NOT notify the guard; it adds an urgent
    `RESET_PC entry` that sends the parked chain back to the start for the next lap. Implemented in cellSpurs.c:
    a per-chain urgent queue, drained by the walker before each command and while parked at a guard (JOB runs it,
    RESET_PC/NEXT redirects the walker), and by a short-lived thread when no walker is running. Guards also count a
    guest-side drop of their count word as a release, and a guard timeout dumps the live command lists. (The NID
    labels in out/EBOOT.imports.json are wrong for cellSpurs: 0x68AAEBA9 is JobGuardInitialize, 0xD5D0B256 is
    JobGuardNotify. The runtime binds by computed NID, so that is cosmetic.)
    Result: all 30 Main.pkz chunks stream in, then Legal.pkz and Common.pkz, and the first RSX packets and guest
    clears arrive. New SPURS jobs: `659A236BCFC590AA` (1808 B), `71C3FEDC068F0BEC` (17,280 B).
11. **Streams2.dat workaround:** `PS3_FS_HIDE=name[,name]` (ppu_fs.cpp) answers ENOENT to open/stat for those
    files. tools/run_proton.sh sets `PS3_FS_HIDE=Streams2.dat` unless `SM_STREAMS2=1`. The game handles the missing
    file cleanly. Expect missing streamed audio until 9 is understood. Our file matches the verified Redump image (CRC
    d1544be2) and decrypts correctly (only the IV-dependent bytes change between candidate IVs), and the game reads it
    raw (StreamingMemCop job = plain DMA copy, no decrypt step found), so the parse itself, or code before
    it, must differ on hardware.

12. **512 MB memset from address 0: sceNpTrophyGetGameInfo wrote host-endian structs.** numTrophies = 32 read
    back as 0x20000000; the game malloc'd that (NULL) and memset it to 1 (a per-trophy flag array), wiping guest memory
    from 0 including .text, and the Wwise EventManager later called through 0x01010101. Fixed with byte swaps
    (GetGameInfo, GetTrophyInfo) plus `PS3_TROPHY_COUNTS=47,1,2,11,33` from TROPHY.TRP (run_proton.sh sets it).
13. **cellGcmAddressToOffset failure no longer writes 0 to *offset** (libgcm and RPCS3 leave it untouched). The game
    calls it with a literal EA 0 about 156 times per boot (lr 0x0040ADFC). This did not change the picture.
    Update (2026-12, render plan 0c): page-0 calls now happen every frame, mostly from lr 0x003B4614; logging every
    one made run_out.txt ~528 MB. The REFUSED line is now rate limited: the first 8 per lr, then one
    `REFUSED x<count>` line per 65536 calls of that lr, plus an `[a2o-refused]` per-lr summary at exit.
    `GCM_A2O_LOG=1` prints every call again. Return value and *offset are unchanged either way.
14. **Where boot is now (2026-11-16 evening):** Main, Legal, Common, Manhattan, Manhattan_Day, BaseSpiderMan,
    BaseEnemies, BaseApartment and BasePettyCrime .pkz all load, and `video/LogosIntros/MarvelIntro.usm` opens. 14 SPURS
    jobs lifted. Frames present at 30 fps, then drop to about 0.2 fps once the movie starts. **Every frame dumped
    (LD_FRAME_DUMP) is black:** 9 of 10 draw groups die in get_pso because the fragment-program register is 0x1
    (local, offset 0) and VRAM 0..64 KB is all zero. Nothing (PPU, SPU DMA, guard page) ever writes VRAM offset 0.
    Related: job 109 `71C3FEDC068F0BEC` PUTs 96 B from LS 0x4800 to EA 0x0, 0x200, ... 0xE00 (rejected as null-page
    PUTs), so its output base pointer is NULL. Find where that base comes from (job descriptor, then the PPU code that
    fills it). It is probably the same NULL that makes the FP offset 0.

15. **The 0.2 fps stall is not the movie.** With all LogosIntros/*.usm hidden (`PS3_FS_HIDE=...`), presents still go
    from 30 fps to 0.2 fps at about frame 151 (5 s), right after the Base*.pkz opens. The USM is read fine (224 reads)
    when not hidden. At 28 s (`WATCHDOG_AT=20,28`) the main thread is in func_00025118 -> B8870 -> 1875D4 -> B9040
    (worker kick: semaphore_post / event flag) -> B1FD0 (a wait). Candidates: the per-frame "Graphics (RSX)" job chains
    (3 of them, entry `[GUARD G1][JOBLIST frame][NEXT B]`, B = `[SYNC][FLUSH][JOB event][GUARD G3]`). G1 is released
    guest-side every frame, G3 (e.g. 0x12308580) never is, and the walker gives up after 20 s. Also: job
    `D3471809531CBBA8` (img 112) sends SPU user events on port 0, which nothing attached, so they are dropped. Check which
    queue the frame-sync thread waits on and whether it expects these.

16. **Streams2.dat was truncated by our extractor: it is a multi-extent file.** ISO9660 has two STREAMS2.DAT records,
    LBA 328336 (1 GB, flag 0x80 = continues) and LBA 852623 (40 MB). iso_extract.py kept only the last one, so the game
    parsed the 40 MB tail as the file (fix 9 / the overflow). iso_extract.py now joins extents: Streams2.dat is
    1,114,313,620 bytes and starts `000011f8 0001 0001 4269fff4`. It loads cleanly, and PS3_FS_HIDE is no longer
    needed (re-run the extract or `iso_extract.py get` for just that file on an existing setup).
17. **Frame loop stopped at flip 154: SPURS jobs saw a garbage SPU id.** "Graphics (PPU)" chain job
    `D3471809531CBBA8` calls cellSpursGetCurrentSpuId (lqa 0x1C0, word 0x1C8); the runtime only overlaid that kernel
    context for "JOBCRT Ver13" jobs, so it read its own code bytes, picked a garbage per-SPU command-buffer request
    block (0x427E6390 instead of 0x013A5610 + 0x80*(spu-2)) with port 0, sent the request nowhere and polled forever.
    Now every job gets the kernel context (0x1C4 = CellSpurs EA, 0x1C8 = SPU number), and each chain walker has a
    stable SPU number 2..4 (`SPURS_JOB_SPU_BASE/_COUNT/_NUM`): this title only has "CB Async Alloc (SPU2/3/4)"
    allocators (request blocks at 0x013A5610/690/710, ports 20/21/22). Also: a SPURS send_event to an unbound
    port now answers ENOTCONN in the in-mailbox instead of leaving the SPU blocked in rdch.
    Result: executed draw groups 122 -> 482 of 1211 by frame 128, 17 textures cached. Still stops at flip ~154-160:
    main now spins on a "Graphics (RSX)" chain's done slot (0x12308E08). Job 109 `71C3FEDC068F0BEC` still writes
    96 B at EA base+i*0x200+spu*0xC0 with base 0 (null-page PUTs rejected), so a base pointer in its inputs is NULL.
    Instrumented generated code that helped: a spin counter in func_000B1FD0's poll loop (slot address + dump of
    the job-chain object, whose command lists live at obj+0x40..0x5C).

18. **Where it stops now (flip ~155-160, 5 s):** with SPURS_JC_TRACE=0 (trace every chain), two "Graphics (RSX)"
    chains park at their guards as expected and the third ends inside a JOBLIST: job 106 `314DE8210599D96E` loads an
    EA of 0x80006603 from LS 0x7690 and polls it (GET, wait 25 decrementer reads, repeat); that EA is not guest memory,
    the GETs are rejected (past the 8-line [mfc] log cap) and it never sees its value. Job 109 `71C3FEDC068F0BEC`
    likewise uses a NULL base (EA 0x11B, 0x180 + i*0x200). Both inputs are prepared by the PPU or by an earlier job;
    next step is to find the producer of LS 0x7690 in job 106 (its DMA-in list) and of job 109's base (its
    descriptor's u64 parameter 0x0FEFF050 is a pointer into the MAIN THREAD STACK, so the job must run while that
    frame is alive -- check ordering between the PPU's JOBLIST setup and our walker).
    New knobs: `SPURS_JC_TRACE=<chain ea|0>` (0 = all chains), `SPURS_URGENT_LOG=1`, `SPURS_PORT_REMAP=a:b`.

19. **FIXED the flip-154 stall: SPU numbers per job from the chain's priority table** (found with a static
    multi-agent analysis, then confirmed by a run). Jobs 106 `314DE8210599D96E` and 109 `71C3FEDC068F0BEC` index
    3-entry per-SPU tables (job 106: allocator lines built by func_004069F8, 3 x 0x800000 rings; job 109: FP-ring
    lines at 0x013A1E80 built by func_003F5CD0) with the raw cellSpursGetCurrentSpuId; the "Graphics (RSX)" chains'
    priority table is 01 01 09 00 00 (SPUs 0..2 only). Our fixed 2..4 numbering sent SPU 3/4 past the end
    (0x80006603 = the next object's lock word, 0x11B = static data). "Graphics (PPU)" (priorities 00 05 05 05 ..)
    subtracts 2 and needs 2..4. cellSpurs.c now stores each chain's 8-byte priority table (CreateJobChain /
    ...WithAttribute) and takes an SPU number per job from a pool (eligible = non-zero priority, best first, never
    two jobs on one number), released after the job. Result: 30 fps steady, every draw group executes (no PSO drops),
    3,600+ flips in 120 s.
20. **Movies:** the logo movies (LogosIntros/*.usm) hang: the CRI Sofdec SPU task (image 1) sits at pc 0xA70 /
    lr 0x232E4 and the game never leaves MarvelIntro. With them hidden (`PS3_FS_HIDE=ActivisionIntro.usm,
    BeenoxIntro.usm,ColumbiaIntro.usm,Intro.usm,MarvelIntro.usm`) boot goes on to ExtraScreen, VOLoadingFirst,
    FrontScreen.pkz and video/Credits/Credits.usm (menu background?). New jobs keep appearing there (24 lifted).
    Frame dumps (LD_FRAME_DUMP) are still all black even though draws execute.

21. **Reaches gameplay (2026-11-16 evening).** Path: title screen (logo, background, PRESS) -> START -> save
    error "Bad Save Game Version" (no save exists; savedata AutoLoad2 new=1 -> ERR_NODATA) -> "Continue Without
    Saving/Loading" -> main menu NEW GAME -> DIFFICULTY SELECTION -> Chapter 01 "Oscorp Is Your Friend" loading
    screen (01_Tower_*.pkz) -> "Press START To Begin" -> in-game (3D room in the Tower; pause menu works).
    Scripted test input: `PAD_SCRIPT="15:0x0008,24:0x0040,28:0x4000,40:0x4000,55:0x4000,70:0x4000,90:0x4000,
    110:0x0008"` (START, DOWN, CROSS x5, START), 32 SPURS jobs lifted.
    Open problems, in order:
    - **~6 fps in game.** SPU_JOBPROF: image 107 (= `314DE8210599D96E`, Graphics RSX CB allocator; mislabelled earlier as the Wwise job) takes 15-30 s per run (blocks
      until a timeout), other jobs are fast.
    - **Movies with audio hang the CRI player** (MarvelIntro, IntroTower). The SPU decoder tasks are healthy and
      idle; the PPU player (handle +0x3DC state) never reaches the decode state; video-only Credits.usm plays. A
      static workflow traced the state chain (func_008A7BAC/8A79D4 start bit 0x10, func_008A876C, func_008A85C4,
      func_004D018C sets 0x200/0x300); next: PPU_WWATCH on handle+0x3D0 to see where it stops, suspect the @SFA
      audio side (cellAudio). Workaround: run_proton.sh hides *.usm by default (SM_MOVIES=1 to play them);
      `PS3_FS_HIDE` takes `*.ext` suffixes now.
    - **Rendering:** world washed out/grey, striped (mis-swizzled?) textures on the loading screen, menu panels
      opaque black instead of translucent (user report), some images show a blue placeholder.
    - **Saves:** "Bad Save Game Version" on a fresh profile (fixed: NOTES 54).

22. **Graphics fixes (multi-agent analysis of captured frames + draw CSV, then confirmed in game):**
    - Alpha-test reference decoded with the wrong surface-format codes (rsx_fp_alpha_ref tested 14/15/16; the fp16 /
      fp32 targets are CELL_GCM 0xB / 0xC / 0xD). The game's whole UI renders to FP16 targets, so ref 0x3C00 (1.0)
      became 0 and the menu panels' cut-away texels were written black + depth: the user-reported black panels.
    - NV0039 buffer copies (cellGcmSetTransferData, local->local texture moves) were dropped: stale VRAM decoded as
      blue BC1 blocks (logo, difficulty art). Implemented in cellGcmSys.c gcm_2d_method for subchannel 1;
      run_proton.sh sets GCM_SUBCH1_2D=1 (this title only uses subchannel 1 for NV0039).
    - Volume (3D) textures: the colour-grade pass samples a 32x32x32 A8R8G8B8 LUT that fell back to a white 2D
      texture, so every frame was lerped ~20% toward white (washed out). rsx_live_draw.c now decodes/uploads
      Texture3D, adds SRV_WHITE_3D, and passes a vol_mask to the FP decompiler (PSO key unchanged when 0).
    Result: title, main menu, difficulty art render correctly (movies on); in game the contrast is right and the
    "OSCORP TOWER / 5 minutes before the incident" card shows. Still: dark blotches on surfaces (candidate: the
    2048x2048 fmt 0xB2 depth texture at 0x2F20000 fails to decode -- shadow map), ~4 fps in game.

23. **In-game blotches and shadows fixed** (second multi-agent analysis of an in-game capture, diag2/):
    - Depth-as-colour reads (the game rebuilds linear depth by sampling zeta 0x780000 as A8R8G8B8 1120x632):
      zdepth_argb now copies only the sampled window (the snapshot was 1280x720, so reads were stretched ~14%) and
      applies the texture's remap to the SRV (the D24 bytes came out shuffled -> banded garbage depth that every
      light pass used = the dark blotches and ghosting).
    - DEPTH16 shadow atlas (fmt 0xB2, 2048x2048 at 0x2F20000, rendered as two 2048x1024 zetas): depth formats
      0x90-0x93 now take the host-snapshot path, and zdepth_compose() stitches the two halves into one R32F texture
      (log: "[zetatrack] compose #0 0:0x2F20000 2048x2048 pitch=4096 from 2 zetas").
    Result: clean in-game image (lobby, characters, cutscene close-up). Still desaturated/greyish and slightly
    see-through characters; ~5 fps.

24. **Frame rate 4-5 -> ~11 fps in game** (multi-agent perf analysis): SPU_JOBPROF bucketed image_id & 63, so the
    slow "image 43" was job 314DE (Graphics RSX CB-allocator), not Wwise. In game ~900 jobs run per frame and each
    paid ~4 x 256 KB of calloc/memset/memcpy; spurs_job.c now reuses pooled job contexts, builds the job directly in
    their LS, and snapshots LS for the printf service only when a mailbox was used (`SPURS_JOB_LS_SNAPSHOT=1`
    restores the old copy). SPU_JOBPROF now reports per full image id with fingerprints. The main thread is gated
    on cellGcmGetFlipStatus (lr 0x00424624), i.e. on the FIFO drain.
    FIFO resync replay now follows CALLs (4-deep) for label/fence releases.
    **Open: freeze after ~1-2 min in game.** The FIFO walker "circles" at get 0x1584 (unknown methods 0x0798/0x079C/
    0x07A0 on subchannel 1 right before), resyncs to put, skips label 0x48's release, and job 314DE then polls
    GCM label 0x48 (EA 0x20000480) forever ("256 identical transfers ... halting the SPU").

25. **Gameplay reached and controllable** ("R Move camera" tutorial prompt), 11-12 fps in game, 60 fps in menus.
    - FP decompiler: CAL/RET implemented (conditional RET -> `_rsx_retN` guard; CAL inlined, 8 deep). The composite
      PSO 9b509a8a7f293d37 had a conditional RET (skip fog), not a CAL. Did not fix the grey image.
    - FIFO walker: RETURN without CALL no longer jumps to IO 0, resyncs drop the call frame, new-style JUMP decoded,
      strict method headers (GCM_STRICT_HEADERS=1 default; 0 = old lax skip), [FIFOCF] control-flow ring in dumps.
    - **Freeze still there (~2 min in game):** the main ring at IO ~0x88000 holds records [0x1750][0x6668xxxx]
      [JUMP -> SPU-built segment 0x7Axxxx][0]; the walker returns from a segment and finds the ring already
      rewritten (0x880E4 was JUMP 0x207AC7CC when executed, later 0x666851A0) -> invalid word -> resync -> label 0x48
      lost -> job 314DE polls forever. Suspect: the get we report while inside a JUMPed segment, or label/ref
      ordering, lets the game reuse ring space early (diag5/fifo_freeze_excerpt.txt).
    - **Grey image:** the material/albedo colour never reaches the final image (skipping composite 9b509a8a7f293d37
      removes most of the scene); under analysis.

26. **FREEZE FIXED: GPU reports were written into the command ring.** The game issues GET_REPORT with DMA
    0xBAD68000 (CELL_GCM_CONTEXT_DMA_REPORT_LOCATION_MAIN): offsets are into the 1 MB main report window at
    IO 0x0E000000, which it maps itself (MapEaIoAddress 0x14A00000 -> 0x0E000000). We wrote them at the bare IO
    offset = inside the command ring; the report cursor reached the live JUMP-slot ring ~2.5 min in and overwrote
    it with CellGcmReportData {timestamp, value, 0} (the "0x00001750 0x6668xxxx" words are our own timestamps).
    cellGcmSys.c gcm_report_dma_kind()/gcm_report_ea() now resolve 0xBAD68000 through 0x0E000000 (0xFEED0001 stays
    plain IO); the live/Vulkan/Metal occlusion paths pass the kind. 7-minute run: no freeze, 7-14 fps.
    Also new: LD_FPCONST_FORCE=<pso>:<slot>.<xyzw>=<f> to A/B one fragment constant.
    Material PSO 669752d665ed5a92 constants are sane (c0 = 1.0039 tint, c3 = (1,0) affine, c5.w = 0 fade), so the
    grey image comes from elsewhere (composite fog 9b509a8a7f293d37 next).

27. **The grey look is (mostly) the art.** Composite constants: fog colour c15 = (0.08, 0.02, 0.006) at weight
    c14.w = 0.216, and forcing it off (LD_FPCONST_FORCE=9b509a8a7f293d37:14.w=0) leaves the image as grey. The
    material pass's albedo (local 0x99AA200, DXT1 512x512, decoded from an LD_MEMDUMP) is a genuinely grey scratched
    plaster texture (mean chroma ~1/255). Remaining colour suspects are smaller: texture sRGB decode / packer sRGB
    output not implemented in the live path (gamma bits 0x7 everywhere), and colourless faces (skin shaders).

28. **Movies play, with sound (no fix needed any more).** With nothing hidden (`SM_MOVIES=1`, now the default in
    tools/run_proton.sh) the whole chain plays at 30 fps: legal screen, MarvelIntro, ColumbiaIntro, ActivisionIntro,
    BeenoxIntro, Intro.usm (Oscorp / Daily Bugle cinematic, subtitled), then the title screen over Credits.usm, and
    IntroTower.usm after NEW GAME. AUDIO_WAV mix capture: non-silent from ~6 s on, following the cuts. The hang in
    20/21 was most likely a side effect of the SPURS SPU-number pool (frame-154 stall) and the report-DMA fix (26);
    the PPU_WWATCH diagnosis was not needed. PAD_SCRIPT for NEW GAME with movies on: add ~110 s to the times in 21.
    Still open: in game the image is grey and washed out with ghostly, plaster-like characters (user: "looks
    messed up"), so 27's "it's the art" is at best partial; in-game audio is choppy (user report; ~11 fps).

29. **IN-GAME GRAPHICS FIXED: the RSX depth-bounds test was not implemented.** A per-draw capture (LD_F12_CAPTURE)
    of the Oscorp lobby showed the material pass (surface 0x1180000) producing the correct lit, coloured scene, and
    the very next draw -- the sky dome (PSO cba21bcef1db3fea, depth test OFF) -- painting over all of it. The game
    keeps the sky to background pixels with NV4097_SET_DEPTH_BOUNDS_TEST (0x0380 enable, 0x0384/0x0388 min/max
    floats) = [1, 1], and clips every deferred light with per-light bounds (151 of ~1300 draws use it; the capture
    CSV now logs `dbt=min/max`). The "grey plaster / ghostly characters" look (27) was the fog-coloured sky plus the
    leaked lights over the scene, not the art.
    rsx_live_draw.c: render_state_t.depth_bounds (PSO key), ld_create_gfx_pso() builds a pipeline-state stream with
    DEPTH_STENCIL1.DepthBoundsTestEnable via ID3D12Device2 when the guest enables it, sink_end_impl sets
    OMSetDepthBounds (ID3D12GraphicsCommandList1). Needs D3D12 OPTIONS2.DepthBoundsTestSupported (vkd3d: Vulkan
    depthBounds; logged once as "[live-draw] depth bounds: on"). LD_DEPTH_BOUNDS=0 turns it off. A tracked zeta the
    host never cleared or depth-wrote since it was (re)created gets bounds [0, 1] (host depth does not stand for the
    guest's there) -- the one issue a multi-agent review confirmed. Not done in the Vulkan/Metal backends.
    Result: lobby, corridors, characters and offices render solid and lit; movies, menus unchanged. ~10 fps in game.
    Also: tools/run_proton.sh now applies VAR=val arguments before the SM_MOVIES check (SM_MOVIES=0 works).

30. **FRAME RATE ~11 -> ~20-28 fps in game: JOBLIST entries now run in parallel.** How it was found (diag11-13):
    - top -H: "ppu main" 99%, but with PS3_USLEEP_SPIN_US=0 it drops under 13% at the same fps -- it was spinning in
      sys_timer_usleep(30), i.e. WAITING. -O2 for all 65 lifted units (DS_PPU_O2_UNITS, CMake cache only, ~10 min
      build) changed nothing.
    - PS3_FTRACE (deps/ps3recomp/tools/ftrace_report.py): main blocked 49 of 67 ms per frame in func_000B1FD0, a
      usleep(30) loop on a "Graphics (RSX)" job chain's completion word; LD_PRESENT_LOG: flipreq -> flipexec ~75 ms.
    - SPU_JOBPROF=10: job 314DE (RSX command-buffer builder + per-SPU ring allocator) ran ~9,000 times/s at ~92 us
      (8.4 s of every 10 s); everything else < 0.6 s. Counters in its lifted code showed its ring-full poll
      (0x6410) essentially never runs -- the time is real per-draw work (10-20 us/run in menus, 90 us in game).
    - The chain walker ran every JOBLIST entry one after another on one thread; the game's RSX chains (priority table
      01 01 09 = SPUs 0..2) expect them spread over 3 SPUs, and the main thread waits for the whole list.
    cellSpurs.c: jl_run_parallel -- the walker plus pooled "spurs jl N" helpers pull list entries from a shared
    counter (each job still takes its own SPU number from the pool, so per-SPU rings 0x48/0x49/0x4A all get used),
    and the walker waits for the whole list (and for helpers to let go of the stack task) before its next command.
    SPURS_JOBLIST_PAR=<k> caps it (1 = old serial; default = the chain's eligible SPU count). The SPU-number pool now
    waits on a condition variable woken by release (was Sleep(1) per miss). A first version had a use-after-return
    race (a helper touching the walker's stack task after it returned) that wedged the game ~35 s in; fixed with
    jl_task.active. Two multi-agent reviews (job analysis; concurrency) -- no confirmed defects left.
    Also: PS3_FIFO_IDLE_US=<us> (walker idle drain, default 4000) -- 500 made no difference here.
    Not done: 314DE itself is slow (lifted SPU code, ~90 us/run); audio still to check (queue 10 port_send EBUSY
    drops one Wwise event about every frame -- candidate for the choppy sound).

31. **Where the rest of the frame goes (after 30), and SPURS_JOB_LS_ZERO=0.**
    - With lists parallel, job 314DE runs ~20-25k times/s at 80-160 us (scene-dependent), using about 2 of its 3
      SPU numbers on average. Its per-SPU command rings have exactly 3 slots, so 3 at once is a hard limit for it.
    - Inside one run (rdtsc around its three top calls): ~100% is SPU function 0x57B8; an exclusive per-block
      profile (time from each lifted block's entry to the next) puts 0x468C ~23%, 0x1750 ~19%, 0x3CB8 ~10%,
      0x1060 ~8%: vertex skinning / gather loops (shufb bone-index gathers, cuflt, fm/fma). The lifted code runs at
      ~3 host cycles per SPU instruction (0x1060: 275 statements in ~850 cycles) -- fm/fma already use the AVX2
      vector path (spu__x8_*), shufb is pshufb-based. So 314DE is simply ~3x slower than a real SPU; more speed
      needs lifter-level codegen work (keeping SPU registers in host registers across blocks, fewer ctx round trips).
    - JOBLISTs average 55-105 jobs; the walker's end-of-list join waits 0.5-0.7 s per 10 s (not worth pipelining).
    - SPURS_JOB_LS_ZERO=0 (no 226 KB LS clear per job; jm2 does not clear either) is +3.5% fps, every sample
      higher in an A/B; tools/run_proton.sh sets it.
    Gameplay: ~13-28 fps, mean ~20-21 over the Oscorp chapter opening.

32. **SPU float math in RZ hardware mode: in-game ~20.7 -> ~26.6 fps mean, 29.8 (the 30 cap) in a long run.**
    - Microbenchmarks of the x86 SPU helpers (Ryzen 7 5800X): fa/fm ~12 ns latency / ~1.1 ns throughput, fma
      ~15 / ~3.9 ns, vs ~0.2-0.3 for and/shufb -- the exact SPU truncation was emulated through doubles + TwoSum.
      Job 314DE's hot loops (vertex skinning) are fm/fma-heavy.
    - SPU_JOB_RZ: under MXCSR = round-toward-zero | FTZ | DAZ, native IEEE single mul/add/fma ARE the SPU's
      truncating ops for ordinary numbers. spu_helpers.h maps spu_fa/fs/fm/fma/fms/fnms to native SSE/FMA3
      versions that send a vector to the exact path when an operand has exponent 255 (SPU extended range), the
      result is +-FLT_MAX (RZ overflow saturation) or exponent 255, and force zero results to +0. spurs_job.c
      saves/sets/restores MXCSR around each job (jobs may run on guest PPU threads, which need RN). Validated:
      tools/tests/rz_check.c, 30M random vectors per op incl. specials/denormals/cancellation/overflow, 0
      mismatches. CMake: DS_SPU_JOB_RZ (default ON with DS_AVX2) adds -mfma -ffp-contract=off -DSPU_JOB_RZ to
      port/spu/job_*/ ONLY -- a multi-agent review caught that the task image spu_0000_at_* (runs outside the
      window) was in the first version.
    - Result: 314DE 157 -> 94 us per run; mean in-game fps 20.7 -> 26.6 (same route), long run pinned at 29.8.
    - Tried and dropped: a register-cache post-pass (SPU registers in C locals, writeback at exits/calls, with
      path-precise dirty tracking) -- SLOWER (0.157 -> 0.24 ms/run): the hot loops keep ~60 SPU values live on
      x86's 16 vector registers, clang spilled more (hoisted invariants). The lifted code's in-block register use
      was already close to the limit (~3 cycles per SPU instruction). No AVX-512 (32 regs) on Zen 3.

33. **30 fps cap unlocked: gameplay ~30-44 fps (mean ~33.5 on the test route), game speed unchanged.**
    - The frame loop (guest 0x004245B8..) waits until the vblanks since the last frame reach an interval read from
      obj+0x14C78: 1 in menus, 2 in gameplay. tools/patch_lifted.py (run by build_linux.sh after every lift, pattern
      based -- no lifted code in the repo) clamps it: SM_VSYNC_INTERVAL=<n>, default 1; 0 = the game's own value.
    - Game time is real-time based: the scene-driven fps dips of the scripted opening land at the same wall-clock
      samples at 30 and at ~40 fps (diag19 vs diag21), so nothing runs fast.
    - Running at interval 1 dispatches 11 SPURS jobs never seen at 30 fps (dumped by SPU_DUMP_MISS; without them
      "CB Async Alloc" called a garbage pointer and the run aborted) -- lifted with tools/lift_spurs_jobs.py (43 jobs).
    - shufb (SSE) no longer byte-swaps its three inputs and result: index = (sel & 0x0F) ^ 3, and the special
      selectors (bit 7) take a branch. 50M random vectors vs spu_shufb_ref: 0 mismatches. +3.5% fps.
    - PS3_SAMPLE_DELAY_MS=<ms>: the PC sampler hung boot (thread suspension during Wine start-up); delayed, it
      works. Gameplay at interval 1: 86% of main-thread samples are inside Wine (the usleep(30) wait loop) -- the
      main thread still waits ~half the frame on the "Graphics (RSX)" job chain.
    - Why not 60 yet: ~900 command-buffer/skinning jobs (314DE) per frame, 3 SPU slots (the game's per-SPU rings
      and per-SPU scratch areas make more than 3 at once unsafe), ~87 us each -> about 35-40 fps in busy scenes.
      60 needs those jobs ~2x faster, and the FIFO walker's ~23 ms/frame drain on the render thread to roughly halve.

34. **In-game freeze found and fixed; frame pacing measured; first render-thread wins (gameplay window ~27.5 -> ~28.2 fps).**
    - tools/frame_pacing.py <plog>: from LD_PRESENT_LOG flipreq/flipexec/fdone it splits each frame into game
      work (CPU/SPU, ~1.5 ms), the RSX tail (flip request -> the render thread reaching it, ~29 ms) and the flip wait.
      The render thread is the limit; about 45% of that tail is the walker idle, waiting for SPU-built command
      buffers (314DE). VSYNC tick quantisation costs little on top: GCM_FLIP_VSYNC_IMMEDIATE=1 (a VSYNC-mode flip
      completes when the drain reaches it, as HSYNC already does) gained ~0 fps; kept as a knob, default off.
    - Freeze (~1 run in 4, 150-200 s into gameplay, the process alive): two causes, both in the parallel JOBLIST.
      (a) JL_HELPERS had been raised 7 -> 15; with more lists in flight, jobs that wait on other chains' work held
      every SPU number that work needed (stall dump: helpers stuck in the same job 5 s apart, pool waiters, no
      progress). The pool is 7 again (7 x SPURS_RSX_SHARE when sharing). (b) A walker waited forever with
      done == n and active == 1 while every helper was parked with no task -- the count disagreed with who held
      the list. The walker now waits until no helper's ownership slot (set/cleared under s_jl_lock) names its
      task, with 50 ms timed naps, and logs a mismatch once. 6/6 clean runs after both.
    - WATCHDOG_STALL=<s> (default 6, 0 = off): one thread dump, plus the SPURS pool / JOBLIST / helper state, when no
      frame was presented for <s> s (and again 5 s later). A freeze now explains itself.
    - SPURS_RSX_SHARE=2 (off by default): the ring-allocator job families (314DE, C7BD, 71C3) may share an SPU number,
      their GETLLAR..PUT allocator section serialised per number. The first version held the line lock from any
      GETLLAR to job end and froze; it is now held over one GETLLAR..PUT section. ~29.5 vs ~28 fps in the window,
      2/2 clean runs -- not yet the default.
    - Render thread: CMP32 (packed normals) gets a stable-range fetch loop (was the one-vertex path per vertex, 5.6%
      of the thread; exhaustively checked against the reference decode), NOP runs are skipped with live draw on (the
      skip was gated on the live renderer's word flag, though a NOP carries no method), and the dense index remap
      (fix 135's aarch64 path) runs on x86-64 too (200k random cases vs the hash path: identical).
    - The plan from here (render-thread analysis, diag25): CMP32/NOP done; next SSE fetch loops, a SIMD index gather,
      a set-associative vertex cache, waking the walker when SPU command data lands, then get_pso / FIFO decode on
      host pointers. Expected ~38-45 fps; 60 also needs the 314DE jobs ~2x faster.

35. **Render-thread batch 2: exact, but no fps -- the frame is SPU-bound (diag26).**
    - LD_SSE_FETCH (SSE4.1 stable-range fetch loops: FLOAT/HALF/UNORM8/UINT8/SINT16/SNORM16; tens of millions of
      random elements + exhaustive HALF vs the scalar loop: 0 mismatches), LD_SIMD_INDEX (index gather: one
      reservation per batch, pshufb byte swap, SIMD restart compare; 100k random buffers, refs and cuts identical),
      LD_VC_WAYS (4-way converted-vertex cache, 1 = the old direct-mapped one). All default on, each =0/=1 the old path.
      Per-knob runs: each within noise (~29.0 fps either way on the route average).
    - GCM_SPU_KICK=1 (wake the FIFO walker when an SPU DMA lands on its park word / new work): ~0.9 fps SLOWER
      (29.9 -> 29.0): a fence per SPU DMA and extra walker passes cost the SPU jobs more than the earlier wake gains.
      Default off.
    - So the render thread's own work is not what bounds the frame now: it idles on the SPU-built command buffers.
      The lever for 60 is the ~900 314DE jobs a frame (speed, or safely more of them at once: SPURS_RSX_SHARE).
    - Build: clang-cl ignores a bare -ffp-contract=off, so the SPU job sources (-mfma) were fusing a*b+c since 32;
      now /clang:-ffp-contract=off (exact SPU rounding again; ~0.5 fps of the earlier number was the fusion).

36. **SPU job overhead: gameplay ~30 -> ~44.6 fps on the test route (6/6 clean runs, frames checked).**
    - A gameplay PC-sample profile (PS3_SAMPLE=1 PS3_SAMPLE_DELAY_MS=160000 PS3_SAMPLE_RVAS=<file>, symbolised with
      llvm-symbolizer) had getenv as the top exe function: jc_spu_acquire read SPURS_JOB_SPU_NUM for every job (~30k/s),
      and under Wine getenv locks and scans the environment. Cached: 29.9 -> 38 fps. The exe links the CRT statically,
      so boot_main's __imp_getenv cache never saw runtime calls; now every runtime getenv goes through it
      (include/ps3emu/ps3_getenv.h, force-included by project/CMakeLists.txt DS_GETENV_CACHE; PS3_GETENV_CACHE=0 at
      run time = the real environment; _putenv_s callers note the change). An audit found ~17 more uncached getenvs on
      per-task / per-event / per-present paths -- all covered by this.
    - The per-job image fingerprint check (a full content hash under a global lock) is per-thread and lock-free now,
      still a full-content hash every job (XXH3-style, SSE2; 0 collisions over every single-bit flip and word swap of a
      29 KB image). A SAMPLED check was tried first and is unsafe: two variants of one job at one address can differ
      in a few words. SPU_FP_FULL=1 = the old shared cache.
    - RZ float helpers (spu_helpers.h, SPU_RZ_LEAN): only the result is checked -- with exceptions masked an exponent-255
      operand always yields an exponent-255 result -- one compare for exponent 255 and the RZ saturation, and the exact
      slow paths return in registers (__vectorcall). tools/tests/rz_check.c gained exponent-255 and zero/denormal
      partner cases: 0 mismatches in 180M vector ops, lean and old. ~38 -> ~44 fps together with the above.
    - LD_VC_WAYS default back to 1: with 4 ways, entries converted from vertices a concurrent guest write had torn lived
      on (sampled re-checks cover ~3% of the bytes) and showed as spike meshes once the jobs got faster. The torn-insert
      itself predates this (ld_vc insert hashes the source after converting it); with 1 way such entries are evicted
      within a frame or so.
    - Job guards: Notify / Reset / Initialize and the walker's check-and-consume are now one critical section each
      (they ran unlocked; a walker consuming between Notify's count and word stores left the word below the count, and
      the next check booked a phantom guest-side release). Gating guest-side releases off for guards the PPU also
      notifies hung boot -- this title releases the same guards both ways -- so that was not kept.
    - Stall dump now also prints every job guard (word, count, pending, notifies, consumes, guest releases), every chain's
      running flag, the urgent queue, and PS3_STALL_PEEK=addr:len,*ptr:len guest words (run_proton.sh sets this title's
      PPU task manager / job-chain manager). The lost-completion freezes seen during this work (main thread polling the
      task manager at 0xB88E4 or the sequence wait at 0xB29E4) did not recur in 6 runs after the lock and the cache
      fix; if one does, the dump separates a guard-credit problem from the guest task manager's own race.
    - Next for 60 (job analysis, diag27): lifter-level wins for 314DE -- constant-mask shufb specialisation (L1),
      LS addressing without the char-pointer alias barrier (L2), one MFC engine per job slot (R1), and a guarded native
      kernel for the two skinning loops (S1). Expected 1.3-1.9x on the job; SPURS_RSX_SHARE=2 remains untested at this
      speed.

37. **SPU job code/runtime: gameplay ~44.3 -> ~47.4 fps on the test route (headless runs, see below).**
    - Runs work with the TV off: KWin gives the game a placeholder output (menus 60 fps, route baseline 44.3/44.3
      matches the on-TV 44.6). Do not put the exe name in a command line that runs run_proton.sh: its stop() pkill -f
      matches it and kills the caller.
    - SPU_JOB_LS (CMake DS_SPU_JOB_LS, default ON, job images only): LS through ctx->ls_store with no diag gates.
      Job contexts always have ls == ls_store (jctx_reset). Removes every ls-pointer reload; clang now hoists
      loop-invariant gpr loads and shufb mask prep (L1 is worth little after this). Stack traffic rose, net faster.
    - RZ slow paths marked const; SSE cbd/chd/cdd/cbx/chx/cdx (tools/tests/ctl_check.c: 97M checks, 0 mismatches).
    - Pooled job contexts keep their MFC engine, reset to the fresh state (spu_mfc_reset); SPU_JOB_MFC_KEEP=0 = old.
    - Lean LS zeroing (SPURS_JOB_LEAN_ZERO, default 1): the ioBuffer the input list overwrites is not pre-zeroed.
      =2 rebuilds the old layout and compares (separates guest-source races from zeroing errors): 0 zeroing errors.
    - 314DE avg 0.034 ms/job in gameplay (SPU_JOBPROF). Route: new 47.0 (with check) / 47.4, base 43.9 same session.
    - Freeze found (1 of 4 route runs, menus, frame 1638): a pre-existing race in cellSpurs.c, not today's code.
      cellSpursAddUrgentCommand queues and starts a drain thread only if the chain is not running; a walker giving up
      at a guard (20 s) returns without a final drain of s_urgent and then clears running -- a restart (RESET_PC to the
      chain entry, here the "Animation" chain 0x12D9C680, cmd 0x12DBD041) queued in that window is orphaned and the
      main thread waits forever. jc_start (Run/Kick while running=1) and jc_walk_from's re-queue have the same hole.
      Fix next: after running=0 in jc_thread, re-check s_urgent / pending start under the lock and restart. Faster jobs
      shift the timing; 10/10 short boot runs of the new build were clean, a baseline short run hung at boot.

38. **Fixed the lost urgent restart (the NOTES 37 menu freeze).** cellSpurs.c jc_walk_owned: every chain walker
    (jc_thread, jc_walk_from) clears `running` with an interlocked exchange and then re-checks the urgent queue,
    re-claiming the chain and draining if a command for it is queued; AddUrgentCommand pushes and then reads
    `running`, so one side always sees the other. jc_walk_from's hand-off (its claim failed) now pushes, waits for
    room instead of dropping a dequeued redirect, and tries the claim again; jc_start's CreateThread-failure path
    re-checks too; the chain-done event (-1) is sent only after a pass that walked. SPURS_JC_EXIT_RECHECK=0 = the
    old exit. Two rounds of adversarial review (the first found the hand-off hole; the second: no orphan
    interleaving, nits only under thread exhaustion, and Shutdown's plain running=0 can still allow two walkers on
    one chain, as before). Tested: 6 full routes and 14 short boot runs, no freeze. The re-check fired in none of
    them (the race is rare). fps measured during this were disturbed by another session's game + build on this PC.

39. **WIP 2026-11-22 (TV off): bottleneck found, many changes written, NOT yet validated in game.**
    - patches/wip-2026-11-22-runtime.patch = the WHOLE deps/ps3recomp diff against the base (it replaces
      spiderman-runtime.patch when applied; the committed spiderman-runtime.patch is still the validated 1dc22c1
      state). the working notes and test scripts of that round were local and are not in the repo.
    - Headless: with no output attached KWin throttles a vsynced present to 1 fps; run with LD_PRESENT_INTERVAL=0.
    - Bottleneck: the render thread's drain pass (~16-20 ms/frame), not SPU jobs. Evidence: SPURS_RSX_SHARE=2/3,
      PS3_FIFO_IDLE_US 1000/250, GCM_SPU_KICK=1 and GCM_FLIP_VSYNC_IMMEDIATE=1 all gave 0 fps; with FVI the saved
      Q reappeared in the tail. Route baseline headless 48.5 fps.
    - In the WIP patch (all with off-knobs; see each block's comment):
      * boot_main.cpp watchdog: nothing lock-taking while a thread is suspended (stack copied, TEB bounds) --
        fixes a boot freeze at the 8 s sample (20/20 clean boots). VALIDATED.
      * rsx_live_draw.c: batched + lazy render-target barriers (LD_BARRIER_BATCH, LD_LAZY_RT, LD_SURF_STATE_CHECK);
        write_topology fast path / linear index path (LD_LINEAR_INDEX, LD_LINEAR_CHECK) -- workflow stopped during
        items 2-3 (memos), ring reset and SRV dedupe NOT done; check the file compiles before use.
      * cellGcmSys.c/boot_main.cpp: DONE-after-present for FVI (GCM_FLIP_DONE_AT_PRESENT), present after the bottom
        drain (PS3_PRESENT_AFTER_DRAIN), time-based stuck-get (GCM_STUCK_GET_MS), tail poll (GCM_TAIL_POLL_US, off).
      * cellSpurs.c: guard wake via WaitOnAddress (SPURS_JG_WAKE=1), line watch (SPURS_JG_LINEWAKE=0).
      * runtime/spu (crash containment, workflow stopped mid-way -- may be partial): refuse SPU writes to read-only
        segments (SPU_DMA_PROTECT), stop failed jobs (SPURS_JOB_FAIL_STOP).
    - CRASH (real, ~1 per 20 min gameplay, since Nov 17): SPU job image 114 (3F3879F1...) runs on parameter records
      the PPU already rewrote, then DMAs its own LS over guest .text/.data/heap (verdict.json). Suspect: the
      SM_VSYNC_INTERVAL=1 unlock (engine double-buffering assumes 2 vblanks/frame). A 600 s run at interval 1 crashed
      (diag31 VI1_1); the interval-0 arm was not run yet. Next: longrun.sh at SM_VSYNC_INTERVAL=0 vs 1.
    - Next steps: build the WIP, fix any compile error, run each check mode (0 mismatches), A/B fps, frame dumps,
      then finish memos / ring reset / SRV dedupe / FIFO decode / SSE fetch (renderwork.txt findings 4-9).

40. **Validated from the 39 WIP (2026-11-22): render-thread barriers + linear index path, flip ordering, watchdog fix.**
    - In spiderman-runtime.patch now (all exact, with off-knobs):
      * Barriers batched (LD_BARRIER_BATCH) and render targets restored lazily (LD_LAZY_RT): ~800 -> ~91
        ResourceBarrier calls/frame. LD_SURF_STATE_CHECK=1: 0 mismatches in 8.5M checks over a route.
      * write_topology direct (LD_TOPO_DIRECT) and linear indexed triangles (LD_LINEAR_INDEX); LD_LINEAR_CHECK=1:
        0 mismatched corners.
      * cellGcmSys/boot_main: present right after the bottom drain (PS3_PRESENT_AFTER_DRAIN), time-based stuck-get
        resync (GCM_STUCK_GET_MS), and the FVI-only DONE-after-present / tail poll (GCM_FLIP_DONE_AT_PRESENT,
        GCM_TAIL_POLL_US=0) -- off unless GCM_FLIP_VSYNC_IMMEDIATE=1.
      * Watchdog dump copies a suspended thread's stack and looks nothing up until it is resumed (20/20 boots).
    - Effect (headless, 3 runs each): render-thread CPU 60% -> 56%, RSX tail 17.1 -> 15.8 ms, route fps 48.4 vs
      48.0 -- the saved drain time moved into the PPU's wait on the "Graphics (RSX)" chain (CPU/SPU 2.5 -> 3.3 ms).
      So the frame is now co-limited by the PPU frame build (chain wait), not only the drain.
    - NOT merged: patches/wip-guard-wake.patch (cellSpurs.c WaitOnAddress guard wake). With it, 5 of 6 routes broke
      early in gameplay even with SPURS_JG_WAKE=0 (bisected: every build with it broke, every build without it ran):
      the game's collision-broadphase proxy lists (func_0100A2D8 / func_0100A52C walk them without a lock and rely
      on phase ordering) got a NULL next link. Unexplained which non-gated part does it.
    - NOT merged: patches/wip-crash-containment.patch (SPU_DMA_PROTECT, SPURS_JOB_FAIL_STOP), unreviewed.
    - The image-114 crash (NOTES 39) still happens on the merged build (1 of 7 routes today).
    - Headless runs with no display attached: LD_PRESENT_INTERVAL=0.

41. **Lighting/shadow fixes in the Oscorp walk scene (user report: line down the woman's face, shadow pop-in,
    wrong static shadows), plus program memos and a guarded ring reset.** All in rsx_live_draw.c, each with a knob.
    - LD_TEX_EXPAND (default 1): SET_TEXTURE_ADDRESS UNSIGNED_REMAP_BIASED (bit 12) is applied in the live path
      (the translator's expand masks were passed as NULL). The game's DXT5 normal maps use it (ADDRESS 0x00031101) and
      its programs expect -1..1 xy; read 0..1, every normal leaned ~45 deg toward T+B, which split mirrored-UV faces
      at the seam and tilted normal-mapped walls/floors. Literal fragment-constant mode still has no expand path.
    - LD_RECT_CLEAR (default 1): colour/depth clears limited to clip x scissor, as the RSX does. The game packs its
      shadow atlas tile by tile with scissored clears; whole clears erased earlier tiles (a light lost its shadows).
    - LD_POLY_OFFSET (default 1): POLYGON_OFFSET (0x0A68 fill, 0x0A78 factor, 0x0A7C units) -- slope in the PSO,
      constant in window z per draw (D32F targets). The game sets (2,10) on its shadow casters: removes acne stripes.
    - LD_FP_MEMO2 / LD_VP_MEMO (default 1): content-keyed fragment-program memo and multi-entry vertex-program memo;
      LD_MEMO_CHECK=1: 0 mismatches in 33M checks. LD_RING_RESET (default 1, guarded); LD_RING_WRAP_RESET and
      LD_SMP_RECYCLE default 0 (not exact).
    - Verified by recapturing frame 7650 (diag34): smooth shading across the face, 267 shaders with
      _rsx_expand_input. fps unchanged (49.1/48.9 vs 49.0 with all of these off).
    - Not proven: that the pop-in the user saw is fully gone (needs a look in motion).
    - Boot hang (~1 in 25 boots, seen again): the game itself stops ~1-2 s into boot with only the main thread,
      in sys_lwmutex_create right after "allocate(size=0xBB00000)"; the watchdog's 8 s sample then also stops
      printing (probably a lock the stuck thread holds). Not the watchdog's suspend (fixed in 40). Open.
    - Crash experiment (image-114 spray), 10-minute runs (diag31/run_err_XVI*.txt.gz): SM_VSYNC_INTERVAL=0 (30 fps)
      5 of 5 clean; interval 1 (unlocked) 2 image-114 crashes + 1 stall in 6. The unlock is the likely trigger. Next: finish it, then the boot hang,
      then patches/wip-guard-wake.patch's corruption and the remaining render items (srv dedupe, FIFO decode).

42. **Two crashes fixed at the root, plus three render-thread items (2026-11-23).**
    - **Image-114/136 memory spray (the ~1-per-20-min gameplay crash): SPURS urgent commands consumed too early.**
      The game restarts its "Graphics (PPU)" chains every frame as AddUrgentCommand(RESET_PC to the list start) ->
      write the list's first command(s) -> RunJobChain (func_000B1AC4). A parked/idle chain on hardware takes urgent
      commands only when it next runs; our walker took them on its own 1 ms poll, in the gap, and could run last
      frame's command (often a JOBLIST of recycled descriptors). cellSpurs.c now stamps each urgent command with the
      chain's run sequence (bumped by every Run/Kick, incl. the coalesced case, and by a guard open that kicks the
      chain) and a parked/idle chain takes a redirect only after it moved on (fallback SPURS_URGENT_FALLBACK_MS=50);
      a walking walker is unchanged. SPURS_URGENT_AFTER_RUN=0 = old. [urgent-gate] / [urgent-stale] lines every 10 s.
      Result, 10-minute routes at the default 60 fps unlock: 8/8 clean (before: 3 of 6 broke); ~1200 premature takes
      held per run, 0 fallbacks. The SM_VSYNC_INTERVAL unlock was not the cause (only the limiter reads the interval)
      -- it only raised the restart rate. This race also explains why the guard-wake WIP (faster wakes) corrupted
      memory so often; retest that WIP now.
    - **Boot hang (~1 in 25 boots): the wineserver crashed** (SIGFPE in map_dpi_rect from req_get_window_rectangles)
      when the monitor DPI is 0 (no display output, TV off) and the window is per-monitor DPI aware. rsx_null_backend
      now leaves DPI awareness off under Wine (LD_DPI_AWARE=1 forces it). 10/10 boots. run_proton.sh's stop() also
      kills the whole umu tree (a dead wineserver left sessions behind that pkill by name could not see).
    - Render thread (exact, with check modes, all 0 mismatches on a route): texture-table reuse (LD_SRV_DEDUPE;
      LD_SRV_DEDUPE_CHECK=1: 3.5M reuses checked, 0 wrong), small per-draw items (LD_SMALL_OPTS), method-run
      classification + packet merging (LD_RUN_CLASSIFY, LD_MERGE_PACKETS). fps 49.2/49.1 headless (unchanged).
    - Tiled, specialised SSE vertex fetch (LD_SSE_FETCH2, default 1; LD_SSE_FETCH2_CHECK=1: 751M vertices, 0
      mismatches; host differential test libs/video/tests/test_vertex_fetch_sse2.c, 2.1x on the fetch). Render CPU
      53.8% -> 51.5%, fps unchanged (48.4 vs 49.0, noise): the render thread no longer sets the frame (60% -> 51%
      over NOTES 40-42 at a flat ~49 fps); the main thread's wait on the Graphics chains does.
    - Next: retest patches/wip-guard-wake.patch on top of this fix (it targets the PPU's wait on the chains, now
      the larger part of the frame).

43. **Job-guard wake, on top of the NOTES 42 urgent gate: gameplay ~49 -> ~52.7 fps (headless route).**
    - jg_wait_jc waits with WaitOnAddress on a per-guard sequence instead of Sleep(1); JobGuardNotify/Reset/
      Initialize, a Run/Kick (run sequence move) and a guard open that kicks the chain wake the parked walker.
      A redirect push never wakes it, so the gate (urgent commands only after the next run) still holds.
      SPURS_JG_WAKE (default 1; 0 = the old Sleep(1) poll), SPURS_JG_LINEWAKE (0; coherence watch for guest-side
      releases), SPURS_JG_STATS=1 ([jg-stats]: notify->consume ~6-19 us mean, 100% of waited opens woken).
    - Effect: the PPU's wait before each flip request (CPU/SPU in frame_pacing) 3.4 -> 0.7 ms; route 52.7/52.6 fps
      vs 49.1/48.8 with SPURS_JG_WAKE=0. 4/4 ten-minute unlocked runs clean, 0 urgent stale reads.
    - The older WIP's corruption (NOTES 40) was the restart race of NOTES 42, which also hit runs without the WIP
      (GOFF1, SDRAIN, SH2a, VI1_1): the WIP woke walkers the instant a RESET_PC was queued, widening it.

44. **Paused (2026-11-23): render-thread round 2.** With the guard wake the render thread sets the frame again
    (RSX tail ~13.3 ms of the 16.7 ms budget; GPU only ~11% busy with game work). Plan: docs/wip-2026-11-23/
    render_plan_round2.txt (ordered, ~2.5-3.5 ms expected). Tested and rejected as defaults: LD_VCACHE=0, LD_RING_WRAP_
    RESET=1, LD_SMP_RECYCLE=1 (all within fps noise), GCM_FLIP_VSYNC_IMMEDIATE=1 (slower). Batch A was stopped after
    item 1 (cached per-loop getenv in boot_main, reviewed ok) with item 2 (dispatcher prologue) mid-way:
    patches/wip-render-batch-a.patch is the uncommitted diff against the committed tree (unvalidated).

45. **Past the Oscorp cutscene (user play-test, 2026-11-23).** My routes stopped at 215 s, mid-cutscene; the user
    found what follows:
    - Three SPURS jobs never seen before run there and were DROPPED (the game waits for them forever): C7E16E0E069529A7
      (8848 B), ABF79AA11456F0DB (7584 B), F62A090B20C17981 (13312 B; runs when the cutscene is skipped -- the black
      screen). Lifted with tools/lift_spurs_jobs.py from port/spu_miss_done (now 46 jobs). "dispatch MISS ... DROPPED"
      in a log = lift that dump. The earlier claim that the C7E1 miss is harmless background noise was wrong.
    - After the skip every mesh exploded (and ran at ~5 fps): the vertex cache. LD_VCACHE=0 alone fixes it (~25 fps
      in that heavy area) and costs nothing elsewhere; run_proton.sh now defaults it off.
    - Testing past the cutscene: PAD_SCRIPT with Select (0x0001) held from 205 s (a press every 0.5 s), 8-minute
      runs (scratchpad longplay_skip.sh -> docs/wip-2026-11-23/).

46. **R1 / start-of-gameplay freeze fixed (user play-test, 2026-11-25): two more unlifted jobs.** After the Oscorp
    cutscene, pressing R1 at the "(Hold) R1 Web Rush" prompt froze the scene (characters stuck in a hug pose, pause
    menu and effects alive). Pressing R1 dispatches two jobs we had never lifted -- `C08013F2D6DEAD1D` (30496 bytes)
    and `49300A6E2F989182` (17280 bytes) -- each DROPPED by the runtime ("anything waiting on it stalls"). Lifted
    both (port/spu = 48 jobs, dumps in port/spu_miss_done); the user then played through with no hang at ~57 fps.
    Full investigation: docs/wip-2026-11-23/r1_freeze.txt.
    - Headless repro needs IntroTower.usm (SM_MOVIES=0 hides it and the game takes another path): hide only the five
      LogosIntros movies, one Select burst at ~205 s, R1 at ~300 s.
    - Still open: (a) a parallel JOBLIST race -- image 114 (`3F3879F19B9F5BA9`, atomic add/sub helpers) sometimes
      gets a misaligned counter pointer, asserts, and the game stalls on it (headless, ~1 in 3 R1 runs; gone with
      SPURS_JOBLIST_PAR=1, which costs ~16 fps); (b) a brief vertex explosion as the R1 scene loads; (c) trail /
      ghosting visuals while moving in gameplay (user report).
    - Runtime: sys_event_flag_cancel (lv2 132) was unregistered and silently returned OK; implemented (waiters leave
      with ECANCELED). sys_event_flag_destroy now answers EBUSY while threads wait (it deleted the lock under them)
      and flag ids are handed out round-robin. Neither triggered in this freeze; kept as real lv2 behaviour.
    - Debug console: `sync [all]` (semaphore values/waiters, event flags with waiters -- a value>0 with a waiter is a
      lost wake), `dump <ea> <len> <file>` (raw guest memory, for diffs). The stall dump names the job each JOBLIST
      helper is running (descriptor, binary EA, fingerprint) and the helper's host tid, for `prof <tid>`.
    - Not causes (ruled out on the way): main-thread deadlock, package loaders, lost semaphore/event-flag wakes,
      lwcond (poll-style), audio output, pad input (every sweep is a fresh report), the resync label replay.

47. **Trails on camera turns = the game's own motion blur; SM_MOTION_BLUR setting (2026-11-26).** The user saw
    "cursor trail" visuals only while turning. The camera blur reprojects each pixel with the previous frame's
    matrix and averages 9-10 taps along that motion, weighted by alpha; characters stay sharp. Two variants:
    fragment programs `e21b573f366cceae` (1200 bytes, 10 taps) and `e6978076b1db2b16` (1120 bytes, 9 taps);
    constants c0 = packed-depth decode, c2/c3/c5 = reprojection rows, c4/c7/c8 = scales, c9.x = step per tap.
    Checked: one blur draw per frame; the previous-frame matrix tracks the camera (~8 deg/frame at a full-stick
    turn), not stale; the smear (~60-80 px, smooth) matches the shader's own math. No translation bug found.
    - `tools/run_proton.sh SM_MOTION_BLUR=<factor>`: 0 = off, 0.5 = half, 1/unset = as the game draws it.
      Verified headless: with 0 every sampled turning frame is sharp, fps unchanged.
    - Renderer tools added on the way (rsx_live_draw.c): `LD_FPSIG=1` (an instruction signature per distinct
      fragment program, constants skipped -- programs share upload slots and the PSO key changes with the
      constants, so neither follows a shader), `LD_FPCONST_SIG=<sig>` (its constants on every draw),
      `LD_FPCONST_FPOFF=<off>`, `LD_FPCONST_FORCE` now also takes a signature, and
      `LD_FPCONST_SCALE=<sig>@<size>:<slot>.<c>*<f>` (the cheap, size-gated scale behind SM_MOTION_BLUR).
    - Also in this round: an SPU halt-assert now prints every job-list helper's job (spurs_jl_dump_helpers_ext).
      The image-114 race (NOTES 46) is still open: both caught asserts ran beside a second image-114 job from
      the same list; not maxContention, not stale local store (SPURS_JOB_LS_ZERO=1 still asserts).
    - The stuck woman overlay seen headless (only with some skip timings) is real geometry drawn every frame
      (present in the G-buffer and depth), i.e. game state/skinning -- not a stale buffer. Not chased further.

48. **Shadow atlas bound white from QuarantineRoom on (user play-test, 2026-11-26).** The user's run reached
    01_Tower_070_CombatLab / 080_QuarantineRoom (furthest yet, no crash). From QuarantineRoom on, the 2048x2048
    DEPTH16 shadow atlas at 0x2F20000 (drawn as two 2048x1024 zetas, NOTES zdepth_compose) failed 152,843 times
    ("[texture-cache] decode failed ... fmt=0xB2") and bound white. Cause (new `[zdepth-miss]` reason log): a draw
    samples the whole atlas while the atlas's top half is its depth target with depth writes on; the bind skipped
    the compose for "the zeta being written". The compose already keeps the current member's last snapshot, so a
    texture larger than the zeta now composes even then; sampling the single zeta being written stays excluded.
    Headless: decode failures 1 -> 0. Not yet seen in QuarantineRoom itself (needs a player).
    - SM_MOTION_BLUR: both blur variants are scaled (per-rule first-hit lines). The user still saw trails with
      little movement at SM_MOTION_BLUR=0, so a different effect makes those -- open.
    - Also seen in that session: the 1024-entry texture cache full 154k times (131k LRU evictions) -- open; and
      cellSaveData uses ./gamedata/dev_hdd0/... while run_proton.sh sets PS3_HDD0_ROOT=hdd0/ -- saves may not
      persist; to check.

49. **SM_MOTION_BLUR now matches the blur by constant layout (2026-11-26).** With SM_MOTION_BLUR=0 the user still
    saw trails "at random" in the same areas: the game uploads more builds of the blur than the two instruction
    signatures of NOTES 47, and the unmatched ones blurred at full strength. The renderer's `LD_MOTION_BLUR=<f>`
    scales c9.x of every program with the blur's constant layout (c0 = packed-depth decode 0.996094/0.00389099/
    1.51992e-5, c1 = (0,0,0,1), c6 = (0.5,0,0,0), >= 12 constants) -- a few float compares per draw, no hashing.
    run_proton.sh SM_MOTION_BLUR maps to it. Headless: >2048 blur draws scaled from 4 upload slots, every sampled
    turning frame sharp, 59 fps. Not yet confirmed by the user in the later areas.

50. **The background smear: the camera blur read its depth from an empty colour twin (2026-12-05).** The user's
    "smear" (stepped, doubled copies of the background on any camera move, even slow ones; characters sharp; still
    there with SM_MOTION_BLUR=0) is the blur pass reading garbage depth, not the blur strength.
    - Chain (half-res, per frame): depth-only draws (colour mask 0) fill the half-res D24S8 zeta 0x46F0000 from the
      full-res depth 0xE60000, with a colour target left bound at the same address; the blur draw then writes
      0x42C0000 from the half-res scene 0x4108000 and samples 0x46F0000 **as an A8R8G8B8 texture** (c0 = the
      packed-depth decode of NOTES 47), stencil-tested so characters are skipped; 0xB40000 alpha-blends 0x42C0000
      over the scene. The texture lookup found the colour surface at 0x46F0000 first -- it exists only because of
      that bound target, never written, black -- so `zdepth_argb` (DS fix 22, the existing depth-as-D24S8-bytes
      path) was never reached: depth 0 everywhere, a constant bogus motion vector over the whole background.
    - Fix (`ld_tex_zeta_over_color`): one counter stamps colour writes (`surface_t.color_gen`: draws with a colour
      mask, colour clears, copies/blits/resolves; 0 at creation) and depth writes (`zdepth_t.depth_gen`: depth-
      writing draws, depth clears). An A8R8G8B8 read of an address that is both reads whichever was written last,
      as the shared memory on the RSX does; the zeta only when `zdepth_argb` succeeds. `[zeta-over-color]` logs
      each address once (only 0x46F0000 here). `LD_ZETA_OVER_COLOR=0` = the old lookup.
    - Verified headless (route below, SM_MOTION_BLUR=0 and default, serial and parallel job lists): before, the
      blur output 0x42C0000 showed the stepped copies while its input 0x4108000 was clean (30% of pixels off in
      the worst frame); after, the same views (the lab shelving mid-jump) are crisp; the default blur is smooth.
    - User play-test on the TV the same day (default blur, normal settings): smear gone, confirmed.
    - Found with two new tools: `LD_PRESENT_SURF_DUMP=<dir>` + `LD_PRESENT_SURF_GATE=<file>` (when the file
      appears, every surface drawn this frame is dumped at the present, 2 frames, `LD_PRESENT_SURF_FRAMES`; no
      readback before or during the frame, unlike LD_F12_CAPTURE, so timing-sensitive bugs survive), and
      `RSX_DRAW_CSV` + `RSX_DRAW_CSV_GATE` on the same file for that frame's draw list (column 33 = zeta offset).
      `LD_RACE_CHECK=1|2` (vertex/index spans rewritten after their draw) stays as a debug knob; very slow.
    - Headless route to the walk (user's repro: skip the cutscene with Select, hold/release R1, walk + jump):
      menus closed-loop on the frame dumps (the "Bad Save Game Version" dialog's highlighted row), PAD_SCRIPT for
      Select 190-240 s / R1 holds / X, PAD_STICK_SEQ forward; PAD_FILE stops being read after a long hold (its hold
      counts only fresh reports). The known R1 stall (SPU halt, `[spu-dma] img=143 ... halting the SPU`) still hits
      ~1 in 2 parallel-job-list runs at the Web Rush prompt (NOTES 46) -- open, separate.
    - Also seen: cellSaveData's funcFixed gets ERR_NODATA with no save and the game shows "Bad Save Game Version".

51. **QuarantineRoom freeze; SPU/SPURS efficiency survey; Demon's Souls fix 88 (2026-12-05).**
    - A play session froze ~6 min in, at 01_Tower_080_QuarantineRoom (furthest so far). Not a crash: the
      watchdog showed a JOBLIST (job 314DE, waiting for ring space) and a guard "still closed after 20 s", both
      downstream. The likely root (from a symbolized host stack, not yet confirmed): a Wwise audio job
      (B52870D3C055B007) looping in local store on the one SPU its chain may use, so the audio event manager stopped
      draining its queue and the main thread retried sys_event_port_send -> EBUSY ~1 M times a second (744 MB of
      log). An earlier run passed the same room, so it depends on timing or data. Open.
    - The stall dump now lists every job-chain job running at that moment with its run time, descriptor, binary
      and fingerprint (cellSpurs.c jc_run_enter), so the next freeze names its job.
    - sys_event_port_send's "queue FULL -> EBUSY" line: the first 64, then one per power of two with the total
      (PS3_EVT_FULL_LOG=1 = every one).
    - Survey of Demon's Souls' SPU/SPURS speed-ups: nearly all shared-runtime ones are already in this runtime;
      the big DS wins (native dispatcher, command-queue batching, hot cores) are DS-specific code. One shared one
      was compiled out here: fix 88, the PPU reservation filter (the lifted lwarx never marked the line bitmap, so
      every SPU write to an SPU-reserved line scanned every PPU context). tools/patch_lifted.py resv-filter now
      patches the generated ppu_recomp.h as DS's lifted-code.patch does; PPU_RESV_FILTER=0 = the old scan (A/B).
      Measured (tools/gameplay_route.sh, serial job lists, 2 runs each, interleaved): gameplay 28.4 / 28.5 fps on
      vs 28.0 / 30.8 off -- no gain within noise (DS got +5.8 fps); kept, harmless. Next for speed: measure what
      limits the frame here before optimizing SPURS (DS's critical-path delay method), then job-chain walker
      thread reuse and cheaper per-job dispatch.

52. **What limits the frame in gameplay; the parallel JOBLIST crash fixed (2026-12-06, headless, TV off).**
    - Headless with the TV off works with LD_PRESENT_INTERVAL=0. With LD_PRESENT_LOG set, the "gpu" lines go to
      that log, so tools/run_proton.sh's power guard prints "no gpu line" and continues (warm ~950 ms there).
    - Route: tools/gameplay_route.sh, pacing from LD_PRESENT_LOG per 10 s window, per-thread CPU from /proc.
      Gameplay ranges 13-58 fps. The slow part is the Web Rush and jump rooms right after the cutscene skip:
      ~3000 draws a frame (the walk with the woman ~900-1500, the red room ~570).
    - Serial job lists (SPURS_JOBLIST_PAR=1): heavy rooms 13-16 fps, set by the 314DE command-buffer jobs running
      one at a time (~3100 a frame x ~0.02 ms; the three walker threads together ~100% of one core).
    - Parallel lists (default): ~24 fps there. Per frame: PPU before the flip ~3 ms, flip request -> drain reaches
      it ~24 ms, flip done ~13 ms later. Render thread ~70% busy, idle during that wait.
    - Two causes of that wait:
      * VSYNC flips complete on the next 60 Hz tick, so ~27 ms of work rounds up to 33 or 50 ms.
      * The drain stops at a flip only while less than 64 KB is queued behind it (GCM_FIFO_CATCHUP_BYTES).
        This game always has its next frame queued (up to ~480 KB), so half of all flips -- even in the menus --
        were drained past. The drain ran ~30 ms into the next frame before that flip was presented and
        completed, and every other frame waited for it ([fifo-catchup] counts these every 2000 flips).
    - New knob GCM_FIFO_CATCHUP_BYTES=<bytes> (default 64 KB as before). Heavy-room means over ~8 windows each:
      default ~25-27 fps; GCM_FLIP_VSYNC_IMMEDIATE=1 27.9; both (catch-up 16 MB + immediate) 28.2. Both together
      remove the long completion waits (90th percentile 31 ms -> 0.8 ms). The second heavy room goes ~28 -> ~31
      fps; lighter rooms unchanged. Off by default until a play-test on the TV (NOTES 39-44 history of flip
      timing and exposure).
    - Delay probes (PS3_BURN_FLIP_US, PS3_BURN_DRAIN_US, PS3_BURN_JOB_NS + PS3_BURN_JOB_FP; ps3_ftrace.h, off unless
      set):
      * +2 ms per frame in the drain: no change -- it was absorbed by the flip wait.
      * +2 ms on the PPU at each flip request: ~-1 fps, within noise.
      * +5 us per 314DE job: changed the scripted route's path, so no reading.
      * LD_RES_SCALE=2 broke the closed-loop menus (frame dump size), so no reading.
    - With both flip knobs on, the render thread is ~88% busy in the heavy rooms: it is the next limit (~29 ms of
      CPU a frame at 3000 draws, ~10 us a draw). perf (cpu-clock:u, 40 s):
      * vertex fetch/convert ~23% (rsx_vertex_fetch_tiled, fetch_batches_hoisted, remap, copies);
      * Wine/vkd3d/driver 17%;
      * per-draw submit (sink_end_impl) 11%;
      * FIFO decode + method dispatch ~22%;
      * get_pso ~4%, texture hashing ~3%;
      * the test's frame dumps ~4%.
      The skinned vertices are rebuilt by SPU jobs every frame, so the vertex work cannot be cached; moving that
      conversion to the GPU (raw big-endian buffers decoded in the vertex shader) is the big remaining lever.
    - **Parallel JOBLIST crash fixed** (image 114/155, job 3F3879F19B9F5BA9, heqi 0xD180, NOTES 46-47; ~1 run in 2
      before):
      * Cause: a list thread claimed an index, then waited for an SPU number. The pool is not fair (the thread
        that releases a number usually takes it back), so later indices of the same list ran first, many job
        lengths early. [jl-starve] counted 65,536+ starts more than 12 behind the list in one run, the last one on
        the chain that then asserted.
      * Fix: jl_work takes the SPU number first, then the index (SPURS_JL_ACQUIRE_FIRST, default 1; 0 = old; not
        with SPURS_RSX_SHARE>1).
      * Result: 18-21 [jl-starve] per run (host preemption only). Asserts: 3 of 6 parallel runs before; 0 of 5
        after (ord_a, cu, cu_vsi, perf_r, perf_r2); 2 in the A/B run with =0. fps unchanged.
      * Why the late start breaks the job (the game reusing the parameter record of a job that has not read it
        yet) is inferred from the lifted code (the bad EA comes from word +56 of the job's input record), not
        traced.

53. **Overnight 2026-12-06 (headless, TV off): render thread -17%, the SPU job chain now sets the frame, two
    stability fixes, freeze tracing.** Measured on tools/gameplay_route.sh with FD_MENUS_ONLY=1 (frame dumps only
    in the menus), heavy Web Rush / jump rooms (~3000 draws a frame), means over ~9 ten-second windows per run.
    - **Render-thread round 3** (plan from a multi-agent design pass; each item behind a knob, adversarially reviewed,
      every check mode run in game with 0 mismatches). tools/run_proton.sh turns them on (SM_RENDER_R3=0 = all off):
      * LD_LIN_REUSE (linear-path fallbacks reuse their own gathered indices; 5.7k reuses checked/300 frames),
        LD_GATHER_COMPACT (branch-free restart compaction), batch A (LD_RUN_LEAN, PS3_LOOP_ENV_CACHE; runtime
        default on), LD_RUN_TABLE + GCM_WALK_HOIST (O(1) next-act, walker switches hoisted; 885M/967M checks),
        LD_PSO_KEY_MEMO + LD_VTEX_FASTMASK (97M checks), LD_CB_REUSE + LD_PSCB_REUSE (constant blocks reused
        76-81% vertex / 51-55% pixel, root CBVs skipped; 29M hits checked), LD_IA_FIXED (index/vertex views kept per
        command list), LD_SURF_FILTER, LD_FETCH_RANGE2, LD_CSV_FASTOUT, LD_HEAP_START_CACHE, LD_PLAIN_RUN (fast lane
        for plain method headers, 474M headers checked).
      * Render CPU per frame 28.0 -> 23.3 ms (-17%), render thread 83% -> 68% busy. fps unchanged (~29.6): see below.
      * Test-only: frame dumps write a row at a time with a kept readback buffer (LD_DUMP_ROWBUF, ~12x faster per
        dump), LD_FRAME_DUMP_GATE / FD_MENUS_ONLY, the AddressToOffset REFUSED log rate limit (GCM_A2O_LOG=1 = all),
        counters ([call-stats] under LD_FLUSH_STATS, more [linear-index] detail).
    - **What sets the frame now** (delay probes, PS3_BURN_*): +2 us per 314DE job (~2 ms a frame of job time)
      cost +2.5 ms a frame; +3 ms in the drain cost +0.9 ms. The frame (~33.8 ms, smoothly distributed, not
      vblank-quantised with the flip knobs on) is the latency of the SPU job chains: the drain idles ~8 ms a frame
      waiting for command buffers, the PPU main thread spends half its time in its usleep(30) wait for the
      Graphics chain. SPURS_RSX_SHARE=2 (more 314DE jobs at once) does not help (29.2 fps; extra threads compete
      with the render thread). Job threads (perf): 314DE code ~45%, per-job fingerprint hash of the 30 KB binary
      5.7%, memcpy 7.7% (spurs_job.c copies the whole binary into LS for every job -- jm2 skips the reload when the
      same binary is already resident: a candidate, with care for job data that persists between jobs).
    - **Graphics chain structure** (SPURS_JC_TRACE=all now works -- it parsed "all" as hex 0xA -- plus
      SPURS_JC_TRACE_FROM=<s>): the RSX chains are SYNC/JOBLIST pairs with some JOBLISTs back to back; the two
      "Graphics (PPU)" chains append single JOB commands one at a time behind an END marker (~10-35 per lap,
      SYNC + LWSYNC once per lap). The walker runs single JOBs one after another; on hardware they overlap on the
      chain's 3 SPUs. SPURS_JOB_BATCH=1 (default 0, chain filter SPURS_JOB_BATCH_CHAINS, reviewed) runs a scanned
      run of JOBs in parallel, but almost never fires: when the walker arrives only one JOB is written yet. Real
      overlap needs hardware's model -- the walker hands each JOB to an SPU and goes on, waiting only at
      SYNC/LWSYNC/GUARD/END (keeping the status JOB before a GUARD in order). Next big lever.
    - **Stability:**
      * Share mode keeps the NOTES 52 start order: with SPURS_RSX_SHARE>1 a list thread peeks at the next index,
        takes the number that job needs, then claims exactly that index (CAS); 0 asserts in 2 share runs (6 before).
      * FIFO park grace: a frame in the heavy rooms is ~70 ms at worst, and the 50 ms GCM_PARK_GRACE_MS resynced
        past a command-buffer hole an SPU job had not filled yet (lab2: "FIFO resync (jump-park)", then 314DE polled
        a label forever = the R1/img=143 stall). run_proton.sh sets GCM_PARK_GRACE_MS=2000: 0 resyncs in the 32
        runs since (1 in ~12 before).
      * Parallel JOBLIST fix (NOTES 52): 0 image-155 asserts in ~40 parallel runs with it.
    - **Wwise ("Ak") freeze reproduced headless** (2 of ~8 long runs reaching the Lab): first a JobGuardNotify on
      the Ak guard 0x01334280 while it is still open ("pending 1 -> 2" -- the audio PPU got one batch ahead of the
      walker; the same precursor is in the user's QuarantineRoom crash log), in one run then job EF2189CB5987FF58
      (image 272) asserting at pc 0x90 on zero inputs, then queue 10 EBUSY forever. Root cause open (what delivers
      the extra completion event on queue 9). SPURS_AK_TRACE=<guard> keeps a ring of the guard's notifies/consumes,
      its chain's jobs, queue-9 pushes/receives and SPU halts and prints it at the first stacked notify / halt; on
      in every run since: not recurred in 8 long traced runs (the stacked notify only in grace4, untraced).
    - Tools: tools/run_proton.sh SM_EXE=<exe> (run another build), tools/gameplay_route.sh FD_MENUS_ONLY=1.

54. **Saving and loading work (2026-12-06).** Every new profile used to get "Bad Save Game Version" (Delete File /
    Continue without saving) and no save was ever written. The game's title check calls cellSaveDataAutoLoad2; with
    no save its stat callback answers ERR_NODATA, and the runtime then returned CELL_OK -- a first-boot workaround
    for flOw -- so the game took the load as done, checked the version in its still-empty buffer and called it bad.
    AutoLoad2 now returns the SDK's CELL_SAVEDATA_ERROR_NODATA (flOw's non-_2 AutoLoad keeps the workaround;
    PS3_SAVEDATA_NODATA_OK=1 brings it back for AutoLoad2).
    - Headless: a fresh profile goes from the title straight to the main menu (NEW GAME / SETTINGS / EXTRAS). New
      Game creates the save with AutoSave2 (PARAM.SFO, ICON0.PNG, the 50 KB GAMEDATA) and saves again at
      checkpoints. Next boot: AutoLoad2 reads GAMEDATA, the menu shows CONTINUE, and CONTINUE resumes in gameplay
      at the last checkpoint (01_Tower_040_Lab in the test) without the intro rooms.
    - Saves live in gamedata/dev_hdd0/home/00000001/savedata/BLUS30828SM2012_SAVE (gitignored).
    - tools/gameplay_route.sh accepts the main menu as well as the old dialog (save_dialog_rows.py also measures the
      menu's black top band and prompt bar). Its runs save to recordings/smear/<TAG>/gamedata (PS3_GAMEDATA_ROOT),
      empty each run, so the route always plays New Game and never touches the player's saves.
    - tools/run_proton.sh now turns the two flip settings on by default (GCM_FLIP_VSYNC_IMMEDIATE=1,
      GCM_FIFO_CATCHUP_BYTES=0x1000000) after the user's TV play-test: title to QuarantineRoom in 4.5 min, mostly
      55-60 fps, 32-49 in the Lab / PathSeparation rooms, no asserts or stalls.

55. **Higher internal resolution and picture options (2026-12-06, headless, Lab scene from a save).**
    - LD_RES_SCALE (the runtime's internal resolution scale, DS fixes 74/108) works on this game: 1.5x, 2x, 3x
      (3840x2160) and 4x (5120x2880) all render the Lab correctly (frames checked: the suit weave and edges sharp,
      post effects in place), no device errors. fps unchanged (~31: the SPU jobs bound the frame); GPU busy 13% at 1x,
      26% at 3x, 37% at 4x on the test PC, so 3x leaves room for 60 fps. Seen once per run, harmless so far: a 140x79
      colour target below the 128 px scale floor drawn while a scaled zeta is bound ("[res-scale] colour 140x79").
    - The Demon's Souls recomp's picture options (its fix 217, D3D12 part) are ported: libs/video/rsx_post_fx.h,
      third_party/smaa/smaa_hlsl.h (+ gen_smaa_hlsl.py), ld_post_apply / ld_smaa in rsx_live_draw.c, hooked into
      rsx_live_draw_present after the window follow; the post pass runs at the presented surface's own (scaled) size,
      then the usual copy / box / bilinear into the window. PS3_AA=fxaa|smaa, PS3_SHARPEN, PS3_VIBRANCE,
      PS3_CONTRAST, PS3_LUT(_PRESET/_STRENGTH), PS3_VIGNETTE, PS3_GRAIN, PS3_DISPLAY_GAMMA (+ LD_TITLE_GAMMA=1),
      PS3_ANISO (= LD_ANISO). Barriers go through ld_rb, SRV copies through srv_cpu_src (this renderer's dedupe and
      state-check rules). LD_PRESENT_DUMP=<prefix> LD_PRESENT_DUMP_AT=<frames> dumps the presented surface and the
      swap chain image (test only). Ported by one agent, reviewed by two (no defects); tested in game:
      * all off: the swap chain image is byte-identical to the presented surface (2 frames);
      * FXAA: ~4% of values change (edges), SMAA ~1.2% (edges only; the stair steps on the suit outline smoothed);
      * all filters (SMAA, sharpen 0.6, vibrance 0.5, contrast 1.2, film LUT, vignette 0.7): whole image graded;
      * SMAA at 2x: smooth edges after the downsample; fps the same in every case (~31.5).
    - The game draws its own FXAA in its post shaders; PS3_AA adds ours on top.

56. **Lab scene 31 -> ~38 fps: SPU numbers per SPURS instance, no usleep spin (2026-12-06, headless).** Bench: Continue
    from a save into 01_Tower_040_Lab, player still, fps averaged over 40 s of LD_PRESENT_LOG (one run each,
    run-to-run spread about +-0.8 fps).
    - Wake-up experiments first (all within noise of the 31.3 baseline): GCM_TAIL_POLL_US=50 + GCM_VFLIP_TIMEOUT_MS=200
      31.8, PS3_FIFO_IDLE_US=250 31.2. So the render thread's two 4 ms idle timeouts per frame were not on the
      critical path. Burning 0.3 ms per Ak (audio) job cost 2.7 fps (28.6): the audio chain was.
    - PS3_USLEEP_SPIN_US=0 (now the default in tools/run_proton.sh): 33.7 / 33.6 vs 31.8 / 31.3; =50 gives nothing.
      The main thread's usleep(30) waits on the Graphics chains (func_000B1FD0, the flip-status poll) spun on
      SwitchToThread for a whole core; with the knob they sleep in Wine's NtDelayExecution. ppu main 99% -> 30% CPU.
    - The game has two SPURS instances, "GoliathInst" (5 SPUs) and "AudioInst" (1 SPU: the Ak chain and the three
      streaming chains). The runtime had ONE pool of SPU numbers for every chain, so audio jobs running as SPU 0 of
      AudioInst held SPU 0 of GoliathInst, one of the three numbers the "Graphics (RSX)" chains may use
      (priorities 01 01 09). cellSpurs.c now keeps a pool per instance (the chain's spurs EA from
      CreateJobChain(WithAttribute), logged as "spurs 0x... (SPU pool N)"); PS3_SPU_POOL_GLOBAL=1 = the old single
      pool. 33.5 (global) -> 37.1 / 37.1 (per instance), with the spin off.
    - Also (each within noise, kept because they are free): a job's binary fingerprint is computed before it takes its
      SPU number and handed to the dispatch (spu_workload_job_fingerprint memo; SPU_FP_PREHASH=0 = off); among SPU
      numbers of equal priority a job takes the one the fewest chains may use, so the 2..4 chains stop taking 2 first
      (PS3_SPU_TIEBREAK=0 = lowest number); jc_spu_release wakes only when someone waits; a per-job shared log
      counter no longer bumps. Four runs with all of it: 36.7, 38.1, 36.4 (tie-break off), 37.6 (prehash off).
      A review (3 reviewers + verifiers) found two latent issues, fixed: pool slots of a finalized instance are
      reused and nSpus re-read; the stall dumps hash with spu_workload_job_fingerprint_peek (no memo).
    - Profile at 38 fps (lab3): rsx render 79.5% busy (~20.7 ms/frame: vertex fetch ~27%, FIFO walk ~17%, per-draw
      state ~17%, driver ~14%), job threads ~3.5 cores (fingerprint hash still 7.6% of it, copies ~10.6%).

57. **Lab scene ~38 -> ~40.7 fps; what sets the frame; the gameplay hang; share mode audited (2026-12-06/07, headless).**
    - Delay probes at 38 fps (clean 10 s windows only): +3 ms per frame on the render thread (PS3_BURN_DRAIN_US=3000)
      changes nothing (render has >= 3 ms of slack); +2 us per 314DE job costs +1.6 ms per frame (sensitivity ~0.8);
      +8 us per 3F38 job ~0. So the three "Graphics (RSX)" SPU numbers still set the frame: ~2010 jobs per number
      per frame at ~13 us per job cycle (body ~7.3 + runtime ~2.5-3 + hand-off gap).
    - A1, fused copy+compare (spu_workload.c, spurs_job.c): the per-job 64-bit fingerprint of the whole job binary is
      gone. The registry keeps an immutable clean copy of each identified binary; the LS copy of a job compares
      against it in the same pass (AVX2 when the CPU has it, else SSE2/NEON/scalar); equal -> that entry, no hash.
      Otherwise the other candidate, then a hash of the LS copy. Per-thread job context slot in front of the global
      pool. SPU_FP_FUSED=0 = old path; SPU_FP_VERIFY=1 also computes the old fingerprint: 22.6 M jobs, 0 mismatches.
      38.4 -> 39.5 fps (A1 off vs on, same build).
    - B5: packed 11:11:10 normals (CMP32) decode through tables filled with the old division (bit-identical,
      exhaustive test) instead of divps. Within noise now (the render thread is not critical); LD_CMP32_LUT=0 = old.
    - A2, sticky SPU numbers (cellSpurs.c jl_work): a JOBLIST thread keeps its number for up to 4 consecutive entries
      of its own list (SPURS_JL_STICKY=K, 0/1 = old), yields early to a better-priority or walker waiter; one
      condition variable and waiter count per pool (PS3_SPU_POOL_CV=0 = one). A review found and fixed a deadlock of
      the "polite re-acquire" under SPURS_JL_STICKY_YIELD=2. A3a: coherency list nodes from a free list instead of a
      malloc/free per job (SPU_COH_EMBED=0 = old). 40.7 / 40.8 fps (all on), 40.3 (sticky off), 39.7 (A3a off).
    - Share mode (SPURS_RSX_SHARE=2) is slower (35.5) and NOT safe as implemented: an audit of the lifted 314DE/C7BD/
      71C3 code found the SPU id only selects a 128-byte ring-allocator line (rings of 3x8 MB, labels 0x48-0x4A; 71C3:
      3x3 MB, labels 0x41-0x43), but Edge's per-SPU ring needs allocation order == FIFO release order on each number.
      Two sharers can allocate out of order; when the ring is near full the allocator then frees a block the RSX has
      not read yet (corrupt vertex data). A safe version needs a per-number ticket in claim order. Also: the line lock
      is held across the label poll (plain GET), and it is a no-op outside _WIN32.
    - The gameplay hang: one probe run (+2 us per 314DE job) stopped at a frame with every chain parked at a guard,
      no SPU number held, main in func_000B1FD0's usleep(30) poll (lr 0x000B25F8) of a job-chain manager's lap status
      word. Not caused by today's changes: under the same probe the old single pool stalled in 1 of 2 runs, the
      per-instance pools in 0 of 3 (and 0 of 3 more with an 8 us probe on the old pool). The runtime's guard/urgent
      state was clean (nothing pending, notifies == consumes), so it is the guest's lap protocol losing a status
      write (func_000B2404 clears the previous lap's word without waiting, unlike B20CC/B2654 -- a suspect, not
      proven). The watchdog now prints r30/r31 for every guest thread and, for a thread in that poll, the polled word
      and the manager object (0xA0 bytes), so the next hang names the chain and the lap.
    - Plan for the rest (multi-agent analysis): with one job per SPU number the job side tops out around 50-55 fps
      after the remaining overhead items (calling convention of lifted SPU functions without the Win64 XMM saves,
      cheaper drain/IRQ checks); 60 needs either a safe share mode (tickets) or faster 314DE bodies (dead-store
      elimination in the SPU lifter), and then the render thread (20.7 ms/frame) needs ~5 ms of trims plus a deferred
      D3D12 recording thread. Heavier rooms will stay below 60 for now.

58. **Ticketed SPU sharing + deferred D3D12 recorder: Lab ~40.4 -> ~46.5 fps (2026-12-07, headless).**
    - Share mode (SPURS_RSX_SHARE=2, now the default): the audit in 57 showed sharing was unsafe because two sharers of
      one SPU number could allocate from the ring out of command order. Now each (pool, number, class) has a ticket
      (spurs_job.c): taken together with the JOBLIST index claim (cellSpurs.c jl_claim), so allocation order per number
      = command order; a sharer waits for its turn before its GETLLAR..PUTLLUC section; the ticket retires at PUTLLUC
      (or at job end if it never allocated). Classes: 314DE/C7BD/C08013F2D6DEAD1D and 71C3/49300A6E2F989182 have
      separate lines, so they do not block each other. Non-Windows refuses share. Knobs: SPURS_SHARE_TICKETS=0 (old
      lock), SPURS_SHARE_STICKY/SPREAD/LISTK/JOBTHREADS, SPURS_SHARE_STATS=1 ([share-stats] every 5 s). In the Lab:
      ticket waits 1-2% of jobs (avg 8-70 us), sections ~0.5-2.4 us, 0 re-entries / other-line / unused tickets.
      M=2: 42.4 fps alone, M=3: 40.1 (more helper threads than the job-thread budget).
    - LD_REC=1 (now the default; libs/video/rsx_ld_rec.h, rsx_rec_ring.h): the render thread records D3D12 calls
      through a COM proxy of ID3D12GraphicsCommandList(1) into an SPSC ring, a recorder thread replays them on the
      real list; sync points (waits, readbacks, Present, releases of resources named by queued packets) drain it.
      LD_REC=0 = inline as before, LD_REC=2 = inline replay of the packets (format check), LD_REC_STATS=1.
      Alone it is neutral (39.7: the render thread was not critical); with share mode 46.3.
    - Both on: 46.1-47.7 fps over a 400 s Lab run, 0 stalls, 0 device errors, frames correct; New Game still runs
      through the opening to loading. Not 60 yet: next are the render thread's per-draw costs (FIFO walker batching,
      FP-program memo, constant-buffer dirty ranges) and the job bodies (lifter dead-store elimination).

59. **Render-thread round 4: vertex decode on the recorder thread + quiet-run walker: Lab ~45.8 -> ~51 fps (2026-12-07, headless).**
    - Delay probes at ~46.5 fps: +3 ms in the FIFO drain costs 5.7 fps (sensitivity ~1.0) while +2 us in the 314DE job,
      +8 us in the 3F38 job and +2 ms at the flip request cost nothing: the render thread (~20 ms/frame, 94% busy) was the
      only critical path. The recorder thread was ~70% spin, so it had room.
    - LD_VJOB=1 (default, needs LD_REC=1): the walker snapshots the guest vertex bytes of a draw (rsx_vertex_job_build,
      second SPSC arena in rsx_ld_rec.h, LD_VJOB_ARENA_MB) and the recorder decodes them straight into the vertex ring
      (LDR_R_VTXJOB, rsx_vertex_job_decode = the same fetch code). Draws with inline arrays, frequency/modulo streams, a
      vertex-cache hit or a sparse snapshot over 200% of the dense size stay synchronous. LD_VJOB=2 compares every job with
      a synchronous decode of live memory: 8.5 M jobs, 0 mismatches. Alone 45.8 -> 49.3 fps.
    - GCM_QUIET_LOOP=1 (tight loop over quiet plain headers), GCM_FIFO_PREFETCH=1, GCM_RUN_END_TABLE=1, LD_CONST_TRIM=1
      (copy/compare only the vertex-program constants a program can read, const_gen skips the 8 KB compare):
      GCM_QUIET_LOOP=2 checked 349 M headers, 0 mismatches. Alone ~+1.7 fps. Both lanes: ~51 fps. SM_RENDER_R4=0 = off.
    - Built but measured as no gain, left OFF: LD_FP_PROBE/LD_FPA_N/LD_BIND_MEMO/LD_TEX_PREFETCH/LD_FPSAN_FAST (lane C),
      LD_REMAP_STAMP/LD_PLAN_INIT_FAST/LD_SPARSE_PREPARE/LD_SPARSE_BLOCK (lane D), LD_IDX_PREFETCH. Not built: a
      previous-draw get_pso memo (too many hidden inputs). LD_STATS_PSO=1 prints how often draw inputs repeat.
    - Left on the render thread now (~19 ms): sink_end_impl 10%, get_pso 9%, gather_compact_linear + remap_build 11%,
      FIFO walk 10%. The recorder is ~45% busy for real. Next: gather/remap on the job side (needs vertex count up front),
      get_pso per-draw memo, lifter dead-store elimination for the jobs.

60. **Render-thread round 5: measured, mostly no gain; all knobs left OFF (2026-12-07).** Lab baseline ~51 fps (render
    thread ~19 ms, still the only critical path). Pinning the render thread to a core / keeping others off its SMT
    sibling: no change (50.7-52.6). Knobs (all default 0, each has a check mode =2, 0 mismatches in the Lab):
    LD_PSO_PREV (previous-draw get_pso memo: matched only 3% of tries, NET LOSS 51 -> 46 fps; the 72% "same as previous
    draw" in LD_STATS_PSO is per-input, not all-inputs-with-bytes), LD_PSO_FAST + LD_FPL_LAST (51.2 -> 51.2),
    LD_SINK_FAST (50.5, no gain), LD_LIN_RELAX=1 (sparse gate relaxed to span <= K*n+64 when LD_VJOB defers: 52.3 / 51.8
    vs 51.0-51.2, +0.5..1 fps; K=3/4 no better). LD_STATS_PSO / LD_LINEAR_STATS give the counters. Conclusion: the
    per-draw CPU work is spread thin (~3000 draws/frame, ~6 us each); another 2-3 ms needs a structural change
    (GPU-side vertex decode, fewer draws via batching consecutive same-state draws, or a second walker thread), not
    more micro-trimming. Beware: the first run of a probe queue sometimes lands in a light 50-draw scene at 60 fps.

## Next steps

1. On a PC without the power problem: rebuild with the recipe above. Lift the 29 KB job (re-dump it). Then see whether
   `Main.pkz` loading continues to the Activision/Beenox intro (CRI USM on the lifted Sofdec SPU task).
2. Tools still to add: an LR → function mapper (the watchdog's `guest-tid ... lr=` lines vs `out/EBOOT.functions.json`),
   and a setup script like DS's SETUP.
3. Remaining small HLE gaps: libgem extras, cellOskDialogSetKeyLayoutOption, cellSaveDataFixedDelete,
   cellCameraGetBufferInfoEx.
