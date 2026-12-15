#!/bin/sh
# Phase 1d's run on the dev tugd, from a VM with every instance stopped: a frozen spare's cost, a new instance from
# the golden /data, a spare handed out, thaw to a window, and KSM with and without -Xnorelocate. Writes one file
# per step in the folder given (default bench/results/android-phase1d).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=$HOME/.tug-android-rt
tug="$here/../../build/tug/bin/tug"
out=${1:-$here/../../bench/results/android-phase1d}
vm() { docker --context tug-android-rt run --rm --privileged --pid=host alpine:latest nsenter -t 1 -m -p sh -c "$1"; }
settle() { sleep "${1:-100}"; vm 'echo 1 > /proc/sys/vm/compact_memory'; sleep 15; }
spare_slot() { vm 'cat /var/lib/tug/android/instances/.spare/instance.json' | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["slot"])'; }
wait_spare_frozen() { until vm 'test -f /var/lib/tug/android/instances/.spare/instance.json'; do sleep 2; done; slot=$(spare_slot); until vm "cat /sys/fs/cgroup/android/slot$slot/cgroup.freeze" 2>/dev/null | grep -q 1; do sleep 2; done; }
kill_spare() { vm "runc --root /run/tug/android/runc kill --all android-slot$(spare_slot) KILL"; sleep 3; }
close_settings() { "$tug" android shell "$1" -- am force-stop com.android.settings; }
spare_stats() { vm "echo zram \$(cat /sys/block/zram*/mm_stat | grep -v '^ *0 '); cd /sys/fs/cgroup/android/slot$(spare_slot); echo spare memory.current \$(cat memory.current) swap \$(cat memory.swap.current); grep -E '^(anon|file|kernel|pagetables|slab|kernel_stack|file_mapped) ' memory.stat"; }
sample() { echo "== $1"; shift; "$here/rt-mac-sample.sh"; "$here/rt-mem.sh" "$@"; }
windows() { "$tug" app windows --json | python3 -I -c 'import json, sys; print(sum(len(s["windows"]) for s in json.load(sys.stdin)))'; }
now() { python3 -I -c 'import time; print(f"{time.time():.2f}")'; }
since() { python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.2f}")' "$1" "$(now)"; }

"$here/rt-ksm-watch.sh" 150 > "$out/ksm-watch-boot.txt" 2>&1 &
"$here/rt-boot.sh" android > "$out/boot-android.txt" 2>&1
wait_spare_frozen; close_settings android; wait
settle; { sample "android idle, spare frozen and compressed" android; spare_stats; } > "$out/mem-frozen-spare.txt" 2>&1
kill_spare; settle; sample "android idle alone" android > "$out/mem-one.txt" 2>&1

"$here/rt-ksm-watch.sh" 150 > "$out/ksm-watch-gold.txt" 2>&1 &
"$here/rt-boot.sh" gold1 > "$out/boot-golden-data.txt" 2>&1
vm 'du -sh /var/lib/tug/android/templates/* /var/lib/tug/android/instances/gold1/data' >> "$out/boot-golden-data.txt" 2>&1
wait_spare_frozen; close_settings gold1; wait
settle; { sample "android and gold1 idle, spare frozen, -Xnorelocate" android gold1; spare_stats; } > "$out/mem-two-and-spare.txt" 2>&1
"$here/rt-ksm-watch.sh" 60 > "$out/ksm-watch-slow.txt" 2>&1

"$tug" android stop android
"$here/rt-boot.sh" pixel > "$out/boot-from-spare.txt" 2>&1
close_settings pixel; wait_spare_frozen
{
  echo "load $(sysctl -n vm.loadavg)"
  "$tug" android freeze gold1; sleep 60; before=$(windows); start=$(now)
  "$tug" android thaw gold1; echo "thaw command: $(since "$start") s"
  "$tug" android shell gold1 -- am start -n com.android.settings/.Settings >/dev/null
  until [ "$(windows)" -gt "$before" ]; do sleep 0.05; done; echo "thaw to Settings window: $(since "$start") s"
  echo "load $(sysctl -n vm.loadavg)"
} > "$out/thaw-compressed.txt" 2>&1

"$tug" android stop pixel; "$tug" android stop gold1; kill_spare
vm "sed -i '/Xnorelocate/d' /usr/share/tug/android/props"
"$here/rt-ksm-watch.sh" 150 > "$out/ksm-watch-relocate.txt" 2>&1 &
"$here/rt-boot.sh" android > "$out/boot-android-relocate.txt" 2>&1
"$here/rt-boot.sh" gold1 >> "$out/boot-android-relocate.txt" 2>&1
close_settings android; close_settings gold1; wait_spare_frozen; wait
settle; { sample "android and gold1 idle, spare frozen, relocating" android gold1; spare_stats; } > "$out/mem-two-and-spare-relocate.txt" 2>&1
echo done > "$out/run-finished.txt"
