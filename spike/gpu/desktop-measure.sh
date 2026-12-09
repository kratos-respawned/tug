#!/bin/sh
# Runs one action against the desktop window and prints what the window showed meanwhile: frames a second (average of
# the whole seconds), the 1 percent low (1000 over the slowest 1 percent of frame intervals), copy plus upload, and the
# app's CPU (one core = 100) and footprint sampled every second.
# Usage: desktop-measure.sh <label> <command> [arguments...]
set -eu
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
log=$S/fedora-desktop/window.log
out=$S/fedora-desktop/results/measure-$1.txt
mkdir -p "$(dirname "$out")"
shift
pid=$(pgrep -f TugGpuSpike.app/Contents/MacOS)
start=$(wc -l < "$log")
samples=$(mktemp)
( while kill -0 "$pid" 2>/dev/null; do
    echo "$(ps -o %cpu= -p "$pid") $(footprint -p "$pid" 2>/dev/null | awk '/phys_footprint:/ {print $2 $3; exit}')"
    sleep 1
  done ) > "$samples" &
sampler=$!
"$@"
sleep 1
kill "$sampler"
tail -n +"$((start + 1))" "$log" | grep '^frames' > "$out.frames" || true
python3 -I - "$out.frames" "$samples" > "$out" <<'PY'
import re, sys
frames, intervals, uploads = [], [], []
for line in open(sys.argv[1]):
    m = re.match(r"frames (\d+) \(guest (\d+)\), copy\+upload ([\d.]+) ms.*intervals (.*)", line)
    if not m: continue
    frames.append(int(m[1])); uploads.append(float(m[3]))
    intervals += [float(x) for x in m[4].split(",") if x]
whole = frames[1:-1] or frames
intervals.sort()
slow = intervals[int(len(intervals) * 0.99)] if intervals else 0
cpu = [float(l.split()[0]) for l in open(sys.argv[2]) if l.strip()]
mem = [l.split()[1] for l in open(sys.argv[2]) if len(l.split()) > 1]
print(f"seconds {len(whole)}  frames a second {sum(whole)/max(len(whole),1):.1f}  min second {min(whole, default=0)}  "
      f"1% low {1000/slow if slow else 0:.1f}  copy+upload {sum(uploads)/max(len(uploads),1):.2f} ms  "
      f"app CPU avg {sum(cpu)/max(len(cpu),1):.0f} % max {max(cpu, default=0):.0f} %  footprint last {mem[-1] if mem else '?'}")
PY
rm -f "$samples"
cat "$out"
