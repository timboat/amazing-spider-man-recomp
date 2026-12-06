#!/bin/bash
# longplay.sh EXE TAG SECS [VAR=val..]: movies off route, long, frame dumps every 60 frames from frame 11000
R=~/Documents/SpiderManRecompDev/amazing-spider-man-recomp; X=$R/port/build/AmazingSpiderMan; X=${X}Recomp.exe
E=$1; T=$2; SECS=$3; shift 3; cp $R/diag30/exe/$E.exe $X; mkdir -p $R/diag35/fd_$T
(cd $R && tools/run_proton.sh $SECS SM_MOVIES=0 LD_PRESENT_INTERVAL=0 PAD_SCRIPT="15:0x0008,24:0x0040,28:0x4000,40:0x4000,55:0x4000,70:0x4000,90:0x4000,110:0x0008,150:0x4000,205:0x0001,205.5:0x0001,206:0x0001,206.5:0x0001,207:0x0001,207.5:0x0001,208:0x0001,208.5:0x0001,209:0x0001,209.5:0x0001,235:0x0001,235.5:0x0001,236:0x0001,236.5:0x0001,237:0x0001,237.5:0x0001,238:0x0001,238.5:0x0001,239:0x0001,239.5:0x0001,265:0x0001,265.5:0x0001,266:0x0001,266.5:0x0001,267:0x0001,267.5:0x0001,268:0x0001,268.5:0x0001,269:0x0001,269.5:0x0001" "LD_FRAME_DUMP=Z:\\home\\timboat\\Documents\\SpiderManRecompDev\\amazing-spider-man-recomp\\diag35\\fd_$T" LD_FRAME_DUMP_EVERY=60 LD_FRAME_DUMP_FROM=11000 "$@" > /dev/null 2>&1)
cp $R/logs/run_err.txt $R/diag35/run_err_$T.txt
f=$R/diag35/run_err_$T.txt
echo "$T fpslines=$(grep -ac '^\[fps\]' $f) frames=$(ls $R/diag35/fd_$T | wc -l) miss=$(grep -ac 'dispatch MISS' $f) ebusy=$(grep -ac 'queue 10 FULL' $f) stalls=$(grep -ac 'WATCHDOG\] stall [0-9]' $f)"
grep -a '^\[fps\]' $f | awk '{printf "%s ",$2} END{print ""}'
