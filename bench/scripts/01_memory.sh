#!/bin/zsh
# Usage: PROC_PATTERN='OrbStack' DOCKER_CONTEXT=orbstack ./01_memory.sh [runs]
# Per process: RSS, `footprint` total (walked regions only) and vmmap "Physical footprint"
# (task ledger, includes hypervisor guest memory, matches Activity Monitor).
# Then container memory from docker stats.
runs=${1:-3}
pattern=${PROC_PATTERN:-OrbStack}
for i in $(seq 1 $runs); do
  echo "== run $i $(date -u +%H:%M:%S)"
  for pid in $(pgrep -f "$pattern"); do
    name=$(ps -o comm= -p $pid | xargs -0 basename)
    rss=$(ps -o rss= -p $pid | tr -d ' ')
    fpt=$(footprint -p $pid 2>/dev/null | sed -n 's/.*Footprint: \(.*\) (.*/\1/p' | head -1)
    vm=$(vmmap --summary $pid 2>/dev/null | sed -n 's/^Physical footprint: *//p;s/^Physical footprint (peak): */peak /p' | tr '\n' ' ')
    top_mem=$(top -l 1 -pid $pid -stats mem | tail -1)
    echo "pid=$pid name=\"$name\" rss_kb=$rss footprint_tool=\"$fpt\" vmmap_phys=\"$vm\" top_mem=$top_mem"
  done
  docker stats --no-stream --format '{{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}'
  sleep 5
done
