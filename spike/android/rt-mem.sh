#!/bin/sh
# Memory of the phase 1b dev tugd's VM and its Android instances at one moment: the Mac's cost of the VM, each
# instance's cgroup and Android's own Used RAM, the VM's meminfo and the KSM counters. Usage: rt-mem.sh [instance...]
set -eu
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
root=$(cd "$(dirname "$0")/../.." && pwd)
tug="$root/build/tug/bin/tug"
echo "load $(sysctl -n vm.loadavg)"
"$tug" status --json | python3 -I -c '
import json, sys
s = json.load(sys.stdin)["status"]
mac, used = s["hostMemoryBytes"] / 1e6, (s["guestMemoryTotal"] - s["guestMemoryAvailable"]) / 1e6
print(f"Mac hostMemoryBytes {mac:.0f} MB; VM used {used:.0f} MB")
for a in s.get("androids") or []:
    name, state, cgroup = a["name"], a["state"], a.get("memoryBytes", 0) / 1e6
    print(f"  {name} {state} cgroup {cgroup:.0f} MB")'
any=""
for name in "$@"; do
  any=$name
  "$tug" android shell "$name" -- sh -c 'dumpsys meminfo | grep -E "Used RAM|Free RAM|Total RAM"' 2>/dev/null | sed "s/^/  $name: /" || echo "  $name: frozen or stopped"
done
[ -n "$any" ] && "$tug" android shell "$any" -- sh -c '
grep -E "MemTotal|MemFree|MemAvailable|^Cached|AnonPages|Shmem:|Slab|PageTables" /proc/meminfo
for p in $(pidof system_server zygote64 surfaceflinger); do echo "pid $p $(cat /proc/$p/comm) $(grep ksm_merging_pages /proc/$p/ksm_stat)"; done
cd /sys/kernel/mm/ksm && for f in run pages_shared pages_sharing pages_unshared full_scans general_profit; do echo "ksm $f $(cat $f)"; done'
true
