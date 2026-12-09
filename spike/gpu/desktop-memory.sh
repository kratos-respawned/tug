#!/bin/sh
# Records where the desktop VM's memory is, into $S/fedora-desktop/results/memory-<label>/: footprint's regions (their sum
# against phys_footprint shows whether guest RAM is counted once), the app's own counters and the guest's meminfo over ssh.
# Usage: desktop-memory.sh <label>
set -eu
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
desktop=$S/fedora-desktop
dir=$desktop/results/memory-$1
mkdir -p "$dir"
pid=$(pgrep -f TugGpuSpike.app/Contents/MacOS)
footprint -p "$pid" > "$dir/footprint.txt" 2>&1
ssh -i "$desktop/ssh-key" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR tug@192.168.245.2 \
  'cat /proc/meminfo /proc/uptime; grep -E "^(pgfree|compact_)" /proc/vmstat' > "$dir/guest.txt"
grep 'memory footprint' "$desktop/window.log" | tail -1 > "$dir/counters.txt"
awk '/phys_footprint:/ {print "phys_footprint", $2, $3}' "$dir/footprint.txt"
awk '/^ *[0-9.]+ [KMG]B/ && !/TOTAL|phys_footprint/ {n = $1; u = $2; s += (u == "GB" ? n * 1024 : u == "KB" ? n / 1024 : n)}
     END {printf "regions %d MB\n", s}' "$dir/footprint.txt"
cat "$dir/counters.txt"
awk '/^(MemTotal|MemFree|MemAvailable|Cached|Shmem|AnonPages):/ {printf "%s %d MB  ", $1, $2 / 1024} END {print ""}' "$dir/guest.txt"
