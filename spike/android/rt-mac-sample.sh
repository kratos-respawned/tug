#!/bin/sh
# One line of what the Mac pays for the phase 1d dev tugd: Tug's hostMemoryBytes, tugd's footprint, vmmap's
# resident, dirty and swapped (compressed or swapped out by macOS) guest memory, Metal memory (GPU buffers), the Mac's compressor and load.
set -eu
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
root=$(cd "$(dirname "$0")/../.." && pwd)
pid=$(cat "$TUG_HOME/tugd.pid")
mac=$("$root/build/tug/bin/tug" status --json | python3 -I -c 'import json, sys; print(round(json.load(sys.stdin)["status"]["hostMemoryBytes"] / 1e6))')
footprint=$(footprint "$pid" 2>/dev/null | sed -n 's/.*Footprint: \([0-9]* [MG]B\).*/\1/p')
guest=$(vmmap --summary "$pid" 2>/dev/null | awk '$1 == "Untagged" { print "resident " $3 " dirty " $4 " swapped " $5 }')
metal=$(vmmap --summary "$pid" 2>/dev/null | awk '/^IOAccelerator \(graphics\)/ { print $3 }')
compressor=$(vm_stat | awk '/stored in compressor/ { s = $NF } /occupied by compressor/ { o = $NF } END { printf "Mac compressor %.0f MB stored in %.0f MB", s * 16384 / 1e6, o * 16384 / 1e6 }')
free=$(memory_pressure | sed -n 's/.*free percentage: //p')
echo "$(date +%T) hostMemoryBytes ${mac} MB; footprint $footprint; guest $guest; Metal resident ${metal:-0}; $compressor; free $free; load $(sysctl -n vm.loadavg)"
