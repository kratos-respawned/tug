#!/bin/sh
# KSM over time on the phase 1d dev tugd, every 10 s for the given seconds (default 180): pages merged, the
# memory saved, ksmd's pace and its CPU over the last 10 s. Usage: rt-ksm-watch.sh [seconds]
set -eu
docker --context "${TUG_CONTEXT:-tug-android-rt}" run --rm --privileged --pid=host alpine:latest nsenter -t 1 -m -p sh -c '
cd /sys/kernel/mm/ksm
ticks() { set -- $(cut -d" " -f14,15 /proc/$(pidof ksmd)/stat); echo $(($1 + $2)); }
start=$(date +%s); last=$(ticks)
while [ $(($(date +%s) - start)) -lt '"${1:-180}"' ]; do
  sleep 10; now=$(ticks)
  echo "t+$(($(date +%s) - start)) s pages_sharing $(cat pages_sharing) profit $(($(cat general_profit) / 1048576)) MB pages_to_scan $(cat pages_to_scan) full_scans $(cat full_scans) ksmd $(((now - last) * 100 / 1000))% of a core"
  last=$now
done'
