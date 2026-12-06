#!/bin/bash
# Fills 3 GiB of guest memory, frees it, and fills it again, sampling every 2 s what the Mac charges the
# VM process and what the whole Mac holds. Shows how fast memory comes back and whether the footprint
# follows the second fill.
# usage: [ENGINE=orbstack_env] alloc_twice.sh <output file>
set -u
source "$(dirname "$0")/${ENGINE:-env}.sh"
out=${1:?output file}
name=tugbench-alloc
phase=before
mac() { vm_stat | awk '/Pages free/{f=$3} /Pages speculative/{f+=$3} /Anonymous pages/{a=$3} /occupied by compressor/{c=$5} END{printf "mac_free=%.0f mac_anonymous=%.0f mac_compressor=%.0f", f*16384/1048576, a*16384/1048576, c*16384/1048576}'; }
watch() {
  local until=$(( $(date +%s) + $1 ))
  while [ "$(date +%s)" -lt "$until" ]; do
    set -- $("$procmem" "$(tugd_pid)")
    echo "$(date '+%T') $phase footprint=$1 $(mac) guest_free=$(docker exec $name awk '/MemFree/{printf "%.0f", $2/1024}' /proc/meminfo)" | tee -a "$out"
    sleep 2
  done
}
docker rm -f $name >/dev/null 2>&1
docker run -d --name $name --tmpfs /m:size=4g alpine sleep 600 >/dev/null
watch 10
for round in first second; do
  phase="$round-fill"
  docker exec $name dd if=/dev/zero of=/m/blob bs=1M count=3072 2>/dev/null
  watch 20
  phase="$round-freed"
  docker exec $name rm /m/blob
  watch 60
done
docker rm -f $name >/dev/null
