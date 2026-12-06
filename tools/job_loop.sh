#!/bin/sh
# Linux: repeat run -> lift dumped SPURS jobs -> rebuild until a run dumps no new jobs (max N rounds).
#   tools/job_loop.sh [rounds=6] [seconds=90]
D=$(cd "$(dirname "$0")/.." && pwd); cd "$D"
PY=${SM_PYTHON:-python3}
for r in $(seq 1 "${1:-6}"); do
  mkdir -p port/spu_miss port/spu_miss_done
  tools/run_proton.sh "${2:-90}" || exit $?
  n=$(ls port/spu_miss | wc -l)
  echo "round $r: $n new job(s): $(ls port/spu_miss | tr '\n' ' ')"
  [ "$n" = 0 ] && exit 0
  cp port/spu_miss_done/* port/spu_miss/ 2>/dev/null   # lift_spurs_jobs regenerates the registry from the folder
  "$PY" tools/lift_spurs_jobs.py deps/ps3recomp port/spu_miss port/spu | tail -1
  mv port/spu_miss/* port/spu_miss_done/
  tools/build_linux.sh > logs/build.log 2>&1 || { echo "build failed"; grep -a FAILED -A5 logs/build.log | head -20; exit 1; }
done
