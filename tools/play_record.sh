#!/usr/bin/env bash
# Play with recording: like tools/run_proton.sh 0, but saves a screenshot every EVERY frames (default 60, about
# one a second) into recordings/<date_time>/ as PNG, so a visual bug can be shown afterwards.
#   tools/play_record.sh [VAR=value ...]        e.g. tools/play_record.sh SM_MOTION_BLUR=0
#   EVERY=30 tools/play_record.sh               (twice a second)
# F12 (with the game window focused, keyboard) also saves a full debug capture of that frame into captures/.
# The game writes PPM; a background converter turns each one into PNG and deletes the PPM, so disk use stays low.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/recordings/$(date +%Y-%m-%d_%H-%M-%S)"
mkdir -p "$OUT/frames" "$OUT/captures"
W() { printf 'Z:%s' "$1" | sed 's|/|\\|g'; }   # Linux path as the Windows program sees it

convert_ppms() {   # every finished PPM in $1 -> PNG (pure Python, no extra packages)
  python3 -I - "$1" <<'EOF'
import sys, os, glob, time, zlib, struct
d = sys.argv[1]
def png(path, w, h, rgb):
    raw = b''.join(b'\x00' + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    def chunk(t, data): return struct.pack('>I', len(data)) + t + data + struct.pack('>I', zlib.crc32(t + data) & 0xffffffff)
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))
for p in sorted(glob.glob(os.path.join(d, '*.ppm'))):
    if time.time() - os.path.getmtime(p) < 2: continue        # may still be being written
    try:
        b = open(p, 'rb').read()
        fields, pos = [], 0                                    # P6 <w> <h> <maxval>, then ONE whitespace byte
        while len(fields) < 4:
            while b[pos:pos + 1].isspace(): pos += 1
            end = pos
            while not b[end:end + 1].isspace(): end += 1
            fields.append(b[pos:end]); pos = end
        w, h = int(fields[1]), int(fields[2]); data = b[pos + 1:]
        if len(data) < w * h * 3: print('short frame, kept', p); continue
        png(p[:-4] + '.png', w, h, data[:w * h * 3]); os.remove(p)
    except Exception as e:
        print('convert failed', p, e)
EOF
}

( while :; do sleep 5; convert_ppms "$OUT/frames"; done ) &
CONV=$!
trap 'kill $CONV 2>/dev/null' EXIT

echo "recording to $OUT (a screenshot every ${EVERY:-60} frames; F12 = full capture)"
"$ROOT/tools/run_proton.sh" 0 "LD_FRAME_DUMP=$(W "$OUT/frames")" "LD_FRAME_DUMP_EVERY=${EVERY:-60}" \
  "LD_F12_CAPTURE=$(W "$OUT/captures")" "$@"
kill $CONV 2>/dev/null; sleep 3; convert_ppms "$OUT/frames"
cp "$ROOT/logs/run_err.txt" "$OUT/run_err.txt" 2>/dev/null
echo "saved $(ls "$OUT/frames" | wc -l) screenshots in $OUT/frames"
