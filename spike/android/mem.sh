#!/bin/sh
# Snapshot of memory at one moment: the dev VM on the Mac, the VM's /proc/meminfo, and, when Android runs,
# dumpsys meminfo and its persistent processes. Usage: mem.sh <label>; writes bench/results/${RESULTS:-android-spike}/mem-<label>/.
set -eu
. "$(dirname "$0")/env.sh"
out="$root/bench/results/${RESULTS:-android-spike}/mem-$1"
mkdir -p "$out"
pid=$(cat "$TUG_HOME/tugd.pid")
{
  date -u +%FT%TZ
  echo "load $(sysctl -n vm.loadavg)"
  "$tug" status --json | python3 -I -c 'import json, sys; s = json.load(sys.stdin)["status"]; print("tug status hostMemoryBytes", s["hostMemoryBytes"], "guest used", s["guestMemoryTotal"] - s["guestMemoryAvailable"])'
  footprint "$pid" | grep -E "Footprint|phys_footprint" | head -3
} > "$out/mac.txt"
docker run --rm alpine cat /proc/meminfo > "$out/vm-meminfo.txt"
if docker exec waydroid true 2>/dev/null && "$adb" -s 127.0.0.1:$adb_port get-state >/dev/null 2>&1; then
  "$adb" -s 127.0.0.1:$adb_port shell dumpsys meminfo > "$out/dumpsys-meminfo.txt"
  "$adb" -s 127.0.0.1:$adb_port shell dumpsys activity processes | grep -iE "^ *\*(PERS|APP)|persistent" > "$out/persistent.txt" || true
  "$adb" -s 127.0.0.1:$adb_port shell ps -A -o RSS,NAME | sort -rn > "$out/ps-rss.txt"
fi
cat "$out/mac.txt"
