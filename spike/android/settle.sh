#!/bin/sh
# Samples what the Mac pays for the dev VM against what the guest holds, to see free memory that has not gone back.
# Usage: settle.sh <output file> [minutes, default 5] [seconds between samples, default 15]
# Each line: seconds since start, the Mac's hostMemoryBytes, guest used (total minus available), free, page cache,
# free memory in blocks under 128 KiB (what tug-agent's compaction is for), and compact_isolated from /proc/vmstat,
# which grows whenever a compaction moved pages. Needs a running container "probe" (privileged alpine).
set -eu
. "$(dirname "$0")/env.sh"
out=$1; minutes=${2:-5}; every=${3:-15}
docker start probe >/dev/null 2>&1 || docker run -d --name probe --privileged alpine sleep infinity >/dev/null
start=$(date +%s)
echo "load $(sysctl -n vm.loadavg)" | tee -a "$out"
while :; do
  t=$(( $(date +%s) - start ))
  mac=$("$tug" status --json | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["status"]["hostMemoryBytes"] >> 20)')
  guest=$(docker exec probe sh -c 'cat /proc/meminfo; echo BUDDY; cat /proc/buddyinfo; echo VMSTAT; grep compact_isolated /proc/vmstat' | awk '
    /^BUDDY/ {m = 1; next}
    /^VMSTAT/ {m = 2; next}
    m == 0 {v[$1] = $2}
    m == 1 {for (i = 5; i <= NF && i < 10; i++) small += $i * 4 * 2 ^ (i - 5)}
    m == 2 {isolated = $2}
    END {printf "used=%d free=%d cache=%d scattered=%d compact_isolated=%d",
      (v["MemTotal:"] - v["MemAvailable:"]) / 1024, v["MemFree:"] / 1024, (v["Cached:"] + v["Buffers:"]) / 1024, small / 1024, isolated}')
  echo "t=$t mac=$mac $guest" | tee -a "$out"
  [ "$t" -ge $((minutes * 60)) ] && break
  sleep "$every"
done
