#!/bin/sh
# One memory snapshot of the dev tugd: tug status, footprint, vmmap --summary, the guest's meminfo. Usage: snapshot.sh <label>.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
pid=$(cat "$TUG_HOME/tugd.pid")
out="$here/$1"
mkdir -p "$out"
{ date -u +%FT%TZ; echo "load $(sysctl -n vm.loadavg)"; memory_pressure | tail -1; sysctl vm.swapusage; } > "$out/when.txt"
"$here/../../../build/tug/bin/tug" status --json > "$out/status.json"
footprint "$pid" > "$out/footprint.txt" 2>&1
vmmap --summary "$pid" > "$out/vmmap.txt" 2>&1
docker run --rm alpine cat /proc/meminfo > "$out/meminfo.txt"
python3 -I -c 'import json,sys; s=json.load(open(sys.argv[1]))["status"]; print("hostMemoryBytes", s["hostMemoryBytes"]//2**20, "MiB")' "$out/status.json"
grep -E "phys_footprint:|IOAccelerator|IOSurface|Untagged|owned unmapped|MALLOC" "$out/footprint.txt" | head -8
