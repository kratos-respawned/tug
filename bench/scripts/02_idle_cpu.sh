#!/bin/zsh
# Usage: PROC_PATTERN='OrbStack' ./02_idle_cpu.sh [runs] [seconds]
# IDLEW from top is cumulative, so wakeups/s = (last - first) / samples.
# Samples the runtime's host processes with top for N seconds per run (first sample dropped,
# top's first CPU sample is meaningless). Prints per-process average %CPU, idle wakeups/s, power.
# Then one docker stats snapshot for guest-side per-container CPU.
runs=${1:-3}
secs=${2:-60}
pattern=${PROC_PATTERN:-OrbStack}
pids=($(pgrep -f "$pattern"))
args=()
for p in $pids; do args+=(-pid $p); done
for i in $(seq 1 $runs); do
  echo "== run $i $(date -u +%H:%M:%S) ${secs}s"
  top -l $((secs + 1)) -s 1 -stats pid,cpu,idlew,power $args \
    | awk -v want="${pids[*]}" '
      BEGIN { n = split(want, w, " "); for (k = 1; k <= n; k++) ok[w[k]] = 1 }
      /^PID/ { sample++; next }
      ($1 in ok) { iw = $3; sub(/\+$/, "", iw); if (sample == 1) first[$1] = iw; last[$1] = iw }
      sample > 1 && ($1 in ok) { cpu[$1] += $2; pw[$1] += $4; cnt[$1]++ }
      END { for (p in cnt) printf "pid=%s samples=%d avg_cpu=%.2f idle_wakeups_per_s=%.1f avg_power=%.2f\n", p, cnt[p], cpu[p]/cnt[p], (last[p]-first[p])/cnt[p], pw[p]/cnt[p] }'
  docker stats --no-stream --format '{{.Name}}\t{{.CPUPerc}}'
done
