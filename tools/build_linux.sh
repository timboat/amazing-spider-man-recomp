#!/bin/sh
# Cross-build AmazingSpiderManRecomp.exe on Linux (clang-cl + lld-link + xwin's Microsoft CRT/SDK),
# the same way demons-souls-recomp's setup/build.py does it. The exe then runs through Proton
# (tools/play_linux.sh).
#   tools/build_linux.sh [ninja targets...]
# Needs: LLVM 19+ with clang-cl (Ubuntu: clang-20 clang-tools-20 lld-20 llvm-20), cmake, ninja,
# and an "xwin splat --use-winsysroot-style --preserve-ms-arch-notation" folder in deps/xwin
# (or SM_XWIN_DIR; a symlink to the Demon's Souls checkout's deps/xwin works).
# Env: SM_LLVM_BIN (default: newest /usr/lib/llvm-N/bin with clang-cl), SM_JOBS, SM_AVX2=0.
set -eu
D=$(cd "$(dirname "$0")/.." && pwd)
XWIN=${SM_XWIN_DIR:-$D/deps/xwin}
newest() { ls -d "$1"/$2 2>/dev/null | sort -V | tail -1; }   # newest <dir> <glob>
LLVM=${SM_LLVM_BIN:-$(dirname "$(newest /usr/lib 'llvm-*/bin/clang-cl')")}
[ -x "$LLVM/clang-cl" ] || { echo "clang-cl not found (set SM_LLVM_BIN)"; exit 1; }
VC=$(newest "$XWIN/VC/Tools/MSVC" '*')
INC_KIT=$(newest "$XWIN/Windows Kits/10/Include" '*')
LIB_KIT=$(newest "$XWIN/Windows Kits/10/Lib" '*')
[ -d "$VC" ] && [ -d "$INC_KIT" ] || { echo "no xwin CRT/SDK in $XWIN"; exit 1; }
export INCLUDE="$VC/include;$INC_KIT/ucrt;$INC_KIT/um;$INC_KIT/shared;$INC_KIT/winrt"
export LIB="$VC/lib/x64;$LIB_KIT/um/x64;$LIB_KIT/ucrt/x64"
MSC=19.$(basename "$VC" | sed -n 's/^14\.\([0-9]*\).*/\1/p')
CMAKE=${CMAKE:-cmake}; NINJA=${NINJA:-ninja}
B="$D/port/build"
if [ ! -f "$B/build.ninja" ]; then
  "$CMAKE" -S "$D/project" -B "$B" -G Ninja -DCMAKE_MAKE_PROGRAM="$(command -v "$NINJA")" \
    -DCMAKE_TOOLCHAIN_FILE="$D/tools/clang-cl-xwin.cmake" -DDS_LLVM_BIN="$LLVM" -DDS_MSVC_COMPAT="$MSC" \
    -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded -DCMAKE_BUILD_TYPE=Fast -DDS_BOOT_HARNESS=ON \
    -DPS3RECOMP_DIR="$D/deps/ps3recomp" -DRECOMP_DIR="$D/port/recompiled" -DSPU_DIR="$D/port/spu" \
    -DDS_AVX2=$([ "${SM_AVX2:-1}" = 0 ] && echo OFF || echo ON) -DPython3_EXECUTABLE="$(command -v python3)"
fi
python3 "$D/tools/patch_lifted.py" "$D/port/recompiled" || exit 1   # title patches on the lifted code
exec "$NINJA" -C "$B" -j "${SM_JOBS:-$(nproc)}" "$@"
