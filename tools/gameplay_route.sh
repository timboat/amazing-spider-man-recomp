#!/usr/bin/env bash
# tools/gameplay_route.sh TAG SECS [VAR=value ...] -- headless route to the first gameplay (docs/NOTES.md 50):
# boot (logo movies hidden, IntroTower kept), title + the "Bad Save Game Version" dialog driven closed-loop on the
# frame dumps (tools/save_dialog_rows.py), New Game, skip the cutscene with Select, hold/release R1 at the Web Rush
# prompt, then walk forward pressing X. ~300 s to the walk. Output: recordings/smear/<TAG>/ (fd = frame dumps every
# $EVERY frames from $FROM -- needed for the menus, so keep FROM <= 300; sd = surface dumps; run_err.txt).
#   EVERY=20 FROM=300 SURF_AT="300 304 308" tools/gameplay_route.sh walk1 345 SPURS_JOBLIST_PAR=1
# SURF_AT: script seconds at which every surface drawn that frame is dumped (LD_PRESENT_SURF_DUMP).
# FD_MENUS_ONLY=1 (perf runs; render plan 0b): frame dumps only until the main menu -- the gate file
# $O/fdgate (LD_FRAME_DUMP_GATE) exists from launch and is deleted there. Unset: dumps all run long, as before.
# Saves go to $O/gamedata (empty each run, so the route always plays New Game and never touches the player's saves);
# pass PS3_GAMEDATA_ROOT=... to use another.
# The R1 stall of NOTES 46 hits about every other run with parallel job lists; SPURS_JOBLIST_PAR=1 avoids it.
R="$(cd "$(dirname "$0")/.." && pwd)"
TAG=$1; SECS=$2; shift 2
O=$R/recordings/smear/$TAG; rm -rf "$O"; mkdir -p "$O/fd" "$O/sd"
PF=$O/pad.txt; : > "$PF"
W() { printf 'Z:%s' "$1" | sed 's|/|\\|g'; }
EVERY=${EVERY:-10}; FROM=${FROM:-0}
FDGATE=(); if [ "${FD_MENUS_ONLY:-0}" = 1 ]; then : > "$O/fdgate"; FDGATE=("LD_FRAME_DUMP_GATE=$(W "$O/fdgate")"); fi
# after the menus: PAD_SCRIPT (wall clock from the first pad read; latched holds) -- PAD_FILE stops being read after
# the Select burst (its hold only counts fresh reports). Select 190-240 s, R1 2-s holds every 8 s 245-405 s, X every 2 s.
PADSCRIPT="190:0x0001,190.5:0x0001,191:0x0001,191.5:0x0001,192:0x0001,192.5:0x0001,193:0x0001,193.5:0x0001,194:0x0001,194.5:0x0001,195:0x0001,195.5:0x0001,196:0x0001,196.5:0x0001,197:0x0001,197.5:0x0001,198:0x0001,198.5:0x0001,199:0x0001,199.5:0x0001,200:0x0001,200.5:0x0001,201:0x0001,201.5:0x0001,202:0x0001,202.5:0x0001,203:0x0001,203.5:0x0001,204:0x0001,204.5:0x0001,205:0x0001,205.5:0x0001,206:0x0001,206.5:0x0001,207:0x0001,207.5:0x0001,208:0x0001,208.5:0x0001,209:0x0001,209.5:0x0001,210:0x0001,210.5:0x0001,211:0x0001,211.5:0x0001,212:0x0001,212.5:0x0001,213:0x0001,213.5:0x0001,214:0x0001,214.5:0x0001,215:0x0001,215.5:0x0001,216:0x0001,216.5:0x0001,217:0x0001,217.5:0x0001,218:0x0001,218.5:0x0001,219:0x0001,219.5:0x0001,220:0x0001,220.5:0x0001,221:0x0001,221.5:0x0001,222:0x0001,222.5:0x0001,223:0x0001,223.5:0x0001,224:0x0001,224.5:0x0001,225:0x0001,225.5:0x0001,226:0x0001,226.5:0x0001,227:0x0001,227.5:0x0001,228:0x0001,228.5:0x0001,229:0x0001,229.5:0x0001,230:0x0001,230.5:0x0001,231:0x0001,231.5:0x0001,232:0x0001,232.5:0x0001,233:0x0001,233.5:0x0001,234:0x0001,234.5:0x0001,235:0x0001,235.5:0x0001,236:0x0001,236.5:0x0001,237:0x0001,237.5:0x0001,238:0x0001,238.5:0x0001,239:0x0001,239.5:0x0001,245:0x0800,245.5:0x0800,246:0x0800,246.5:0x0800,253:0x0800,253.5:0x0800,254:0x0800,254.5:0x0800,261:0x0800,261.5:0x0800,262:0x0800,262.5:0x0800,269:0x0800,269.5:0x0800,270:0x0800,270.5:0x0800,277:0x0800,277.5:0x0800,278:0x0800,278.5:0x0800,285:0x0800,285.5:0x0800,286:0x0800,286.5:0x0800,293:0x0800,293.5:0x0800,294:0x0800,294.5:0x0800,300:0x4000,301:0x0800,301.5:0x0800,302:0x0800,302:0x4000,302.5:0x0800,304:0x4000,306:0x4000,308:0x4000,309:0x0800,309.5:0x0800,310:0x0800,310:0x4000,310.5:0x0800,312:0x4000,314:0x4000,316:0x4000,317:0x0800,317.5:0x0800,318:0x0800,318:0x4000,318.5:0x0800,320:0x4000,322:0x4000,324:0x4000,325:0x0800,325.5:0x0800,326:0x0800,326:0x4000,326.5:0x0800,328:0x4000,330:0x4000,332:0x4000,333:0x0800,333.5:0x0800,334:0x0800,334:0x4000,334.5:0x0800,336:0x4000,338:0x4000,340:0x4000,341:0x0800,341.5:0x0800,342:0x0800,342:0x4000,342.5:0x0800,344:0x4000,346:0x4000,348:0x4000,349:0x0800,349.5:0x0800,350:0x0800,350:0x4000,350.5:0x0800,352:0x4000,354:0x4000,356:0x4000,357:0x0800,357.5:0x0800,358:0x0800,358:0x4000,358.5:0x0800,360:0x4000,362:0x4000,364:0x4000,365:0x0800,365.5:0x0800,366:0x0800,366:0x4000,366.5:0x0800,368:0x4000,370:0x4000,372:0x4000,373:0x0800,373.5:0x0800,374:0x0800,374:0x4000,374.5:0x0800,376:0x4000,378:0x4000,380:0x4000,381:0x0800,381.5:0x0800,382:0x0800,382:0x4000,382.5:0x0800,384:0x4000,386:0x4000,388:0x4000,389:0x0800,389.5:0x0800,390:0x0800,390:0x4000,390.5:0x0800,392:0x4000,394:0x4000,396:0x4000,397:0x0800,397.5:0x0800,398:0x0800,398:0x4000,398.5:0x0800,400:0x4000,402:0x4000,404:0x4000,405:0x0800,405.5:0x0800,406:0x0800,406:0x4000,406.5:0x0800,408:0x4000,410:0x4000,412:0x4000,414:0x4000,416:0x4000,418:0x4000,420:0x4000,422:0x4000,424:0x4000,426:0x4000,428:0x4000,430:0x4000,432:0x4000,434:0x4000,436:0x4000,438:0x4000,440:0x4000,442:0x4000"
(cd $R && tools/run_proton.sh "$SECS" \
   PS3_FS_HIDE=ActivisionIntro.usm,BeenoxIntro.usm,ColumbiaIntro.usm,Intro.usm,MarvelIntro.usm \
   "PAD_FILE=$(W "$PF")" "PAD_SCRIPT=$PADSCRIPT" "PAD_STICK_SEQ=300:2000:128,0,128,128" "LD_PRESENT_SURF_DUMP=$(W "$O/sd")" "LD_PRESENT_SURF_GATE=$(W "$O/gate")" "LD_FRAME_DUMP=$(W "$O/fd")" LD_FRAME_DUMP_EVERY=$EVERY LD_FRAME_DUMP_FROM=$FROM \
   "PS3_GAMEDATA_ROOT=$(W "$O/gamedata")" "${FDGATE[@]}" "$@" > "$O/runner.txt" 2>&1) &
RUNNER=$!
put() { # wait until the file is consumed (empty), then write the next command
  for ((k = 0; k < 60; k++)); do [ -s "$PF" ] || break; sleep 0.05; done
  printf '%s\n' "$1" > "$PF"; }
T0=$(date +%s); TS=$T0
at() { local now=$(( $(date +%s) - T0 )); [ $1 -gt $now ] && sleep $(( $1 - now )); }
# menus: the title / press start / main menu (same timings as the old routes)
# Boot timing varies run to run, so the title and the save check are driven closed-loop on the frame dumps:
# START every 4 s until the main menu is up. A fresh profile goes straight to the menu (NOTES 54); a save from an
# older build may still bring up "Bad Save Game Version" (Delete File / Continue without saving): DOWN until
# Continue is lit, then X. save_dialog_rows.py measures the rows (and the menu's black top band and prompt bar).
DLG=$R/tools/save_dialog_rows.py; st=none; last=0
dstate() { local f; f=$(ls -t "$O/fd"/*.ppm 2>/dev/null | sed -n 2p); [ -n "$f" ] || { echo none; return; }
  python3 -I "$DLG" "$f" | awk '{d=$3; c=$5; b=$7; t=$9; p=$11; if (b<5 && c>60 && d<30) print "cont"; else if (b<5 && d>60 && c<30) print "del"; else if (t<5 && p>28 && p<42) print "menu"; else print "other"}'; }
at 12
for ((k = 0; k < 400; k++)); do
  st=$(dstate); now=$(( $(date +%s) - T0 )); echo "$now s $st" >> "$O/route.txt"
  if [ "$st" = cont ]; then put 0x4000; break; fi
  if [ "$st" = menu ]; then break; fi
  if [ "$st" = del ]; then put 0x0040; sleep 2.5; continue; fi
  if [ $((now - last)) -ge 4 ]; then put 0x0008; last=$now; fi
  sleep 0.5
done
off=$(( $(date +%s) - T0 - 28 )); [ $off -gt 0 ] && T0=$((T0 + off))
echo "menu ($st) at $(( $(date +%s) - T0 )) s (shift ${off}s)" >> "$O/route.txt"
if [ ${#FDGATE[@]} -gt 0 ]; then rm -f "$O/fdgate"; echo "frame dumps off (FD_MENUS_ONLY)" >> "$O/route.txt"; fi
at 40; put 0x4000; at 55; put 0x4000
at 70; put 0x4000; at 90; put 0x4000; at 110; put 0x0008; at 150; put 0x4000
# SURF_AT="t1 t2 ..." (script seconds): dump every live surface at the end of that frame (gate file appears,
# then goes away so the next one re-arms) -- no readback before the frame, so the timing is not disturbed
( T1=$TS; for t in ${SURF_AT:-}; do now=$(( $(date +%s) - T1 )); [ $t -gt $now ] && sleep $(( t - now ));
    : > "$O/gate"; sleep 0.4; rm -f "$O/gate"; echo "surf-dump gate at $t s" >> "$O/route.txt"; done ) &
wait $RUNNER
cp $R/logs/run_err.txt "$O/run_err.txt"; cp $R/logs/run_out.txt "$O/run_out.txt"
echo "$TAG frames=$(ls "$O/fd" | wc -l) $(grep -a '^\[fps\]' "$O/run_err.txt" | tail -3 | awk '{printf "%s ",$2}')"
