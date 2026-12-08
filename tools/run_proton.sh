#!/usr/bin/env bash
# Linux: run port/build/AmazingSpiderManRecomp.exe (the Windows build, tools/build_linux.sh) through
# Proton via umu-launcher, like demons-souls-recomp's linux/play.sh. Same settings and power guard as
# tools/run_dev.sh (the Windows dev runner).
#   tools/run_proton.sh [seconds=0 (0 = until the game exits)] [VAR=value ...]   (SM_EXE=<exe> picks another build)
# Logs: logs/run_out.txt, logs/run_err.txt. Unknown SPU jobs are dumped to port/spu_miss.
# umu: umu-run on PATH, deps/umu/umu/umu-run, or SM_UMU=/path/to/umu-run. Prefix: wineprefix/.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SECS="${1:-0}"; shift || true
EXE="${SM_EXE:-$ROOT/port/build/AmazingSpiderManRecomp.exe}"   # SM_EXE=<path>: run another build of the exe
[ -f "$EXE" ] || { echo "not built: $EXE (tools/build_linux.sh)"; exit 2; }
UMU=${SM_UMU:-$(command -v umu-run || true)}
[ -n "$UMU" ] || for c in "$ROOT/deps/umu/umu/umu-run" \
    "$ROOT/../../DemonsSoulsRecompDev/demons-souls-recomp/deps/umu/umu/umu-run"; do
  [ -f "$c" ] && { UMU=$c; break; }
done
[ -n "$UMU" ] || { echo "umu-run not found (set SM_UMU)"; exit 2; }
mkdir -p "$ROOT/logs" "$ROOT/hdd0" "$ROOT/hdd1" "$ROOT/port/spu_miss" "$ROOT/wineprefix"
W() { printf 'Z:%s' "$1" | sed 's|/|\\|g'; }   # Linux path as the Windows program sees it
export PS3_TITLE="The Amazing Spider-Man (ps3recomp dev)"
export PS3_HDD0_ROOT="$(W "$ROOT/hdd0")"
export PS3_HDD1_ROOT="$(W "$ROOT/hdd1")"
export RSX_LIVE_DRAW=1 GCM_NO_TITLE_RECYCLE=1 PS3_NP_STRICT_OFFLINE=1 SPU_INTERP_UNLIFTED=1
export SPU_DUMP_MISS="$(W "$ROOT/port/spu_miss")"
export PS3_PRIO_START=1
export LD_GPU_WARM=2 LD_GPU_TS=1   # see docs/NOTES.md "Power warning"
export SPURS_JC_EVENTS=0
export PS3_TROPHY_COUNTS=47,1,2,11,33   # from TROPHY.TRP (sceNpTrophyGetGameInfo)
# The vertex cache (LD_VCACHE) mostly misses (~5%: skinned vertices change every frame) and keeps torn copies of
# vertices the game was rewriting -- brief spike meshes, and every mesh exploded after the Oscorp cutscene
# (docs/NOTES.md 45). Off costs no fps. LD_VCACHE=1 to turn it back on.
export LD_VCACHE=${LD_VCACHE:-0}
export SPURS_JOB_LS_ZERO=0   # jm2 does not clear LS between jobs; clearing 226 KB per job cost ~3.5% fps (NOTES 31)
# Stall dump (WATCHDOG_STALL): the PPU task manager, main tid, its sub-task counter and the job-chain manager
# (docs/NOTES.md 36), so a freeze shows which side lost the completion.
export PS3_STALL_PEEK="${PS3_STALL_PEEK:-0x01331720:0x130,0x01332550:4,0x012F803C:4,*0x012851FC:0xA0}"
export GCM_SUBCH1_2D=1   # subchannel 1 = NV0039 buffer copies (texture streaming); nothing 3D goes there
# PS3_FS_HIDE=name[,name|*.ext] makes those files look missing to the game. Movies play (docs/NOTES.md 28);
# SM_MOVIES=0 skips them all (~2 minutes of logos + intro before the title screen).
# Render-thread round 3 (docs/NOTES.md 53): exact items, each checked in game with 0 mismatches; render CPU -17% in
# the heaviest rooms. SM_RENDER_R3=0 runs without them (each knob can also be set to 0 on its own).
if [ "${SM_RENDER_R3:-1}" != 0 ]; then
  for kv in LD_LIN_REUSE=1 LD_GATHER_COMPACT=1 LD_RUN_TABLE=1 GCM_WALK_HOIST=1 LD_PSO_KEY_MEMO=1 LD_VTEX_FASTMASK=1 \
            LD_CB_REUSE=1 LD_PSCB_REUSE=1 LD_IA_FIXED=1 LD_SURF_FILTER=1 LD_FETCH_RANGE2=1 LD_CSV_FASTOUT=1 \
            LD_HEAP_START_CACHE=1 LD_PLAIN_RUN=1; do export "$kv"; done
fi
# A self-JUMP park in the command stream is an SPU job's command-buffer hole until the job fills it. The 50 ms
# default grace resynced past holes in the heaviest rooms (~70 ms frames) and the game stalled (docs/NOTES.md 53).
# Render-thread round 4 (docs/NOTES.md 59): vertex decode on the recorder thread (needs LD_REC=1) and the quiet-run
# FIFO loop + trimmed constant block. Checked in game (LD_VJOB=2, GCM_QUIET_LOOP=2): 0 mismatches. SM_RENDER_R4=0 off.
if [ "${SM_RENDER_R4:-1}" != 0 ]; then
  for k in LD_VJOB GCM_QUIET_LOOP GCM_FIFO_PREFETCH LD_CONST_TRIM GCM_RUN_END_TABLE; do export "$k=${!k:-1}"; done
fi
export GCM_PARK_GRACE_MS=${GCM_PARK_GRACE_MS:-2000}
# Flip timing (docs/NOTES.md 52/53): flips complete when executed, and the FIFO drain stops at every flip even with
# the next frame already queued. Play-tested on the TV 2026-12-06 (title to QuarantineRoom, mostly 55-60 fps).
export GCM_FLIP_VSYNC_IMMEDIATE=${GCM_FLIP_VSYNC_IMMEDIATE:-1}
export GCM_FIFO_CATCHUP_BYTES=${GCM_FIFO_CATCHUP_BYTES:-0x1000000}
# PS3_USLEEP_SPIN_US=0: guest usleeps sleep (Wine NtDelayExecution) instead of spinning on SwitchToThread. The main
# thread's usleep(30) waits for the Graphics chains spun a whole core, taken from the SPU job threads: +2 fps in the
# Lab (docs/NOTES.md 56). PS3_USLEEP_SPIN_US=200 = the old default.
export PS3_USLEEP_SPIN_US=${PS3_USLEEP_SPIN_US:-0}
# Ticketed SPU-number sharing (two RSX ring-allocator jobs per number, allocation in command order) and the deferred
# D3D12 recorder thread: together Lab 40.4 -> 46.3 fps (docs/NOTES.md 58). SPURS_RSX_SHARE=1 / LD_REC=0 = off.
export SPURS_RSX_SHARE=${SPURS_RSX_SHARE:-2}
export LD_REC=${LD_REC:-1}
# Picture (docs/NOTES.md 55), passed as VAR=value: LD_RES_SCALE=1.5|2|3|4 renders at 1920x1080 / 2560x1440 / 3840x2160 /
# 5120x2880 inside (any quarter step from 1 to 4); PS3_AA=smaa|fxaa adds anti-aliasing at that size before the window
# copy; PS3_SHARPEN, PS3_VIBRANCE, PS3_CONTRAST, PS3_LUT_PRESET / PS3_LUT / PS3_LUT_STRENGTH, PS3_VIGNETTE, PS3_GRAIN,
# PS3_DISPLAY_GAMMA, PS3_ANISO: the Demon's Souls recomp's picture options. Unset = the game's own picture.
for kv in "$@"; do export "$kv"; done
[ "${SM_MOVIES:-1}" = 0 ] && export PS3_FS_HIDE="${PS3_FS_HIDE:-*.usm}"
# SM_MOTION_BLUR=<factor> (default 1 = as the game draws it): strength of the camera motion blur, which smears the
# background into trails on fast camera turns. 0 = off, 0.5 = half. It scales the per-tap step of every
# fragment program with the blur's constant layout (LD_MOTION_BLUR in the renderer; the game uploads several
# variants, so matching two instruction signatures missed some at random; docs/NOTES.md 47, 49).
[ -n "${SM_MOTION_BLUR:-}" ] && export LD_MOTION_BLUR="$SM_MOTION_BLUR"
cd "$ROOT"
# Under Proton the exe gets its own console window and its output would go there, so (as DS's linux/play.sh)
# a batch file starts it and redirects on the Windows side. Proton's own output: logs/run_proton.txt.
# A killed run can leave truncated files in the hdd1 cache that the next run trusts.
rm -rf "$ROOT/hdd1/cache"; : > logs/run_out.txt; : > logs/run_err.txt
printf '@"%s" "%s" > "%s" 2> "%s"\r\n@exit /b %%ERRORLEVEL%%\r\n' "$(W "$EXE")" \
  "$(W "$ROOT/game/PS3_GAME/USRDIR/EBOOT.elf")" "$(W "$ROOT/logs/run_out.txt")" "$(W "$ROOT/logs/run_err.txt")" > logs/run_game.bat
CMD="$ROOT/wineprefix/pfx/drive_c/windows/system32/cmd.exe"; [ -f "$CMD" ] || CMD=cmd
WINEPREFIX="$ROOT/wineprefix" GAMEID="${GAMEID:-umu-default}" python3 "$UMU" "$CMD" /c "$(W "$ROOT/logs/run_game.bat")" \
  > logs/run_proton.txt 2>&1 &
PID=$!
# stop(): the exe by name, then everything umu started (a crashed wineserver leaves the game's threads, cmd.exe,
# winedevice and the pressure-vessel sandbox behind, invisible to the name match -- docs/NOTES.md 42).
descendants() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do echo "$c"; descendants "$c"; done; }
stop() { pkill -f 'AmazingSpiderMan[R]ecomp.exe' >/dev/null 2>&1; sleep 1; pkill -9 -f 'AmazingSpiderMan[R]ecomp.exe' >/dev/null 2>&1
         local d; d=$(descendants $PID); [ -n "$d" ] && kill -9 $d >/dev/null 2>&1; kill -9 $PID >/dev/null 2>&1; }
# Power guard (docs/NOTES.md): the first one-second gpu line must show >= 500 ms of warm work. Proton's first
# start can take a while (prefix setup), so the clock starts when the exe's first log line appears.
GUARD=${SM_POWER_GUARD:-1}
if [ "$GUARD" = 1 ]; then
  for ((t = 0; t < 1200; t++)); do kill -0 $PID 2>/dev/null || break; [ -s logs/run_err.txt ] && break; sleep 0.1; done
  OK=0
  for ((t = 0; t < 80; t++)); do
    kill -0 $PID 2>/dev/null || break
    L=$(grep -a -m1 -E '^\[live-draw\] gpu [0-9]' logs/run_err.txt 2>/dev/null)
    if [ -n "$L" ]; then
      WMS=$(echo "$L" | awk '{print int($NF)}')
      [ "$WMS" -ge 500 ] || { stop; echo "POWER GUARD: warm only ${WMS} ms in the first second -- stopped ($L)"; exit 3; }
      echo "power guard OK: $L"; OK=1; break
    fi
    sleep 0.1
  done
  kill -0 $PID 2>/dev/null && [ $OK = 0 ] && echo "power guard: no gpu line within 8 s of the first log line (no window yet?) -- continuing"
fi
i=0
while kill -0 $PID 2>/dev/null; do
  [ "$SECS" -gt 0 ] && [ $i -ge "$SECS" ] && { stop; echo "stopped after ${SECS}s"; exit 0; }
  sleep 1; i=$((i + 1))
done
wait $PID; echo "exited rc=$?"
