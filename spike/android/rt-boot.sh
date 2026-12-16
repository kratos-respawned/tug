#!/bin/sh
# Times `tug android start <name>` on the phase 1b dev tugd: to the start command's return, to sys.boot_completed,
# and to the first window of Settings opened right after boot. Prints the load average and the Mac's free memory
# before and after.
set -eu
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
root=$(cd "$(dirname "$0")/../.." && pwd)
tug="$root/build/tug/bin/tug"
name=${1:-android}
now() { python3 -I -c 'import time; print(f"{time.time():.2f}")'; }
since() { python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.2f}")' "$1" "$(now)"; }
windows() { "$tug" app windows --json | python3 -I -c 'import json, sys; print(sum(len(s["windows"]) for s in json.load(sys.stdin)))'; }
echo "load $(sysctl -n vm.loadavg) free $(memory_pressure | sed -n 's/.*free percentage: //p')"
before=$(windows)
start=$(now)
"$tug" android start "$name"
echo "tug android start returned: $(since "$start") s"
tries=0
until [ "$("$tug" android shell "$name" -- getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
  sleep 0.2; tries=$((tries + 1)); [ $tries -lt 900 ] || { echo "no boot after 180 s"; exit 1; }
done
echo "start to sys.boot_completed: $(since "$start") s"
"$tug" android shell "$name" -- am start -n com.android.settings/.Settings >/dev/null
tries=0
until [ "$(windows)" -gt "$before" ]; do
  sleep 0.1; tries=$((tries + 1)); [ $tries -lt 600 ] || { echo "no window after 60 s"; exit 1; }
done
echo "start to the first window (Settings): $(since "$start") s"
echo "load $(sysctl -n vm.loadavg) free $(memory_pressure | sed -n 's/.*free percentage: //p')"
