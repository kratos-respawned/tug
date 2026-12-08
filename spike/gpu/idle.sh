#!/bin/sh
# Idle cost of the launcher: boots the idle guest, waits 30 s, samples 60 s, stops the VM.
# Usage: idle.sh [--no-gpu]   Prints rss and phys_footprint in MB and CPU percent of one core.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
rm -f "$S/vm/share/results/guest-idle.log"
"$here/run.sh" idle kosmickrisp ${1:-} > "$S/launcher-idle.log" 2>&1 &
until pid=$(pgrep -f "^$S/launcher $S/vm"); do sleep 1; done
until grep -q idle-ready "$S/vm/share/results/guest-idle.log" 2>/dev/null; do sleep 1; done
sleep 30
cpu() { ps -o time= -p "$pid" | awk -F'[:.]' '{ print ($1 * 60 + $2) * 100 + $3 }'; }
start=$(cpu)
sleep 60
end=$(cpu)
rss=$(ps -o rss= -p "$pid")
footprint=$(footprint -p "$pid" 2>/dev/null | awk '/phys_footprint:/ { print $2, $3; exit }')
kill "$pid"
wait || true
echo "${1:-gpu} rss_mb=$((rss / 1024)) footprint=$footprint cpu_pct=$(echo "scale=2; ($end - $start) / 60" | bc)"
