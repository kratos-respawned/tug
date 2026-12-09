#!/bin/sh
# Records where the running spike app's memory is, into share/results/memory-<label>/: the app's own kernel counters
# (window log), footprint's regions, vmmap's summary (skipped with quick: it suspends the app) and the guest's meminfo.
# Usage: memory.sh <label> [quick]
set -eu
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
share=$S/vm/share
dir=$share/results/memory-$1
mkdir -p "$dir"
pid=$(pgrep -f TugGpuSpike.app/Contents/MacOS)
footprint -p "$pid" > "$dir/footprint.txt" 2>&1
[ "${2:-}" = quick ] || vmmap --summary "$pid" > "$dir/vmmap.txt" 2>&1
rm -f "$share/results/cmd.log"
echo 'cat /proc/meminfo; cat /proc/buddyinfo; cat /proc/uptime' > "$share/cmd.sh"
i=0; until grep -q '^exit' "$share/results/cmd.log" 2>/dev/null || [ $i -gt 15 ]; do sleep 1; i=$((i + 1)); done
cp "$share/results/cmd.log" "$dir/guest.txt" 2>/dev/null || true
grep 'memory footprint' "$S/vm/window.log" | tail -1 > "$dir/counters.txt"
awk '/phys_footprint:/ {print "phys_footprint", $2, $3}' "$dir/footprint.txt"
cat "$dir/counters.txt"
awk '/^(MemTotal|MemFree|MemAvailable|Cached|Shmem|AnonPages|Mapped):/ {printf "%s %d MB  ", $1, $2 / 1024} END {print ""}' "$dir/guest.txt"
