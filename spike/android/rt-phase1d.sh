#!/bin/sh
# Phase 1d's runs on the dev tugd, one step at a time, each from a VM with every instance stopped:
#   handout     5 x `tug android start` of a new name taking the frozen spare, to Settings' first window
#   thaw        5 x thaw of a frozen, zram-compressed instance to Settings' window
#   idle        the Mac's cost of an extra idle instance (two idle against one, the frozen spare in both)
#   ksm         KSM with two idle instances and a frozen spare; run as `ksm relocate` for the run without -Xnorelocate
#   cost        the empty VM, then one idle instance with the frozen spare behind it, then without
#   open        5 x Settings' cold start in a running instance, `am start` to its window
#   five        one running and four frozen, then two running and three frozen
# Usage: rt-phase1d.sh <step> [relocate] (or sourced with lib, for its helpers) ; writes into $out (default bench/results/android-phase1d/run4).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
tug="$here/../../build/tug/bin/tug"
out=${out:-$here/../../bench/results/android-phase1d/run4}
mkdir -p "$out"
vm() { docker --context "${TUG_CONTEXT:-tug-android-rt}" run --rm --privileged --pid=host alpine:latest nsenter -t 1 -m -p sh -c "$1"; }
free() { memory_pressure | sed -n 's/.*free percentage: //p'; }
loadfree() { echo "load $(sysctl -n vm.loadavg) free $(free)"; }
settle() { sleep "${1:-100}"; vm 'echo 1 > /proc/sys/vm/compact_memory'; sleep 15; }
slot_of() { vm "cat /var/lib/tug/android/instances/$1/instance.json" | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["slot"])'; }
spare_slot() { slot_of .spare; }
wait_spare_frozen() {
  until vm 'test -f /var/lib/tug/android/instances/.spare/instance.json' 2>/dev/null; do sleep 2; done
  slot=$(spare_slot)
  until vm "cat /sys/fs/cgroup/android/slot$slot/cgroup.freeze" 2>/dev/null | grep -q 1; do sleep 2; done
}
kill_spare() { vm "runc --root /run/tug/android/runc kill --all android-slot$(spare_slot) KILL; sleep 3; rm -rf /var/lib/tug/android/instances/.spare" || true; }
close_settings() { "$tug" android shell "$1" -- am force-stop com.android.settings; }
cgroup_stats() { vm "echo zram \$(cat /sys/block/zram*/mm_stat | grep -v '^ *0 '); cd /sys/fs/cgroup/android/slot$1; echo slot$1 memory.current \$(cat memory.current) swap \$(cat memory.swap.current)"; }
sample() { echo "== $1"; shift; "$here/rt-mac-sample.sh"; "$here/rt-mem.sh" "$@"; }
windows() { "$tug" app windows --json | python3 -I -c 'import json, sys; print(sum(len(s["windows"]) for s in json.load(sys.stdin)))'; }
now() { python3 -I -c 'import time; print(f"{time.time():.2f}")'; }
since() { python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.2f}")' "$1" "$(now)"; }
stop_all() { for name in $("$tug" android list --json | python3 -I -c 'import json, sys; print(" ".join(a["name"] for a in json.load(sys.stdin) if a["state"] != "stopped"))'); do "$tug" android stop "$name"; done; kill_spare; }
boot() { "$here/rt-boot.sh" "$1"; close_settings "$1"; }

[ "$1" = lib ] && return
case $1 in
handout)
  stop_all; boot android > "$out/handout-first-boot.txt" 2>&1
  for i in 1 2 3 4 5; do
    wait_spare_frozen; sleep 60
    { cgroup_stats "$(spare_slot)"; "$here/rt-boot.sh" "hand$i"; } > "$out/handout-$i.txt" 2>&1
    "$tug" android stop "hand$i"; vm "rm -rf /var/lib/tug/android/instances/hand$i"
  done ;;
thaw)
  stop_all; boot android > "$out/thaw-boot.txt" 2>&1; wait_spare_frozen; sleep 30
  for i in 1 2 3 4 5; do
    {
      "$tug" android freeze android; sleep 60; cgroup_stats "$(slot_of android)"
      loadfree; before=$(windows); start=$(now)
      "$tug" android thaw android; echo "thaw command: $(since "$start") s"
      "$tug" android shell android -- am start -n com.android.settings/.Settings >/dev/null
      echo "am start returned: $(since "$start") s"
      until [ "$(windows)" -gt "$before" ]; do sleep 0.05; done; echo "thaw to Settings window: $(since "$start") s"
      loadfree
    } > "$out/thaw-$i.txt" 2>&1
    close_settings android; sleep 20
  done ;;
idle)
  stop_all; boot android > "$out/idle-boot.txt" 2>&1; boot gold1 >> "$out/idle-boot.txt" 2>&1; wait_spare_frozen
  settle; sample "android and gold1 idle, spare frozen" android gold1 > "$out/idle-two.txt" 2>&1
  "$tug" android stop gold1; settle; sample "android idle, spare frozen" android > "$out/idle-one.txt" 2>&1 ;;
ksm)
  tag=${2:-norelocate}
  stop_all
  if [ "$tag" = relocate ]; then vm "sed -i '/Xnorelocate/d' /usr/share/tug/android/props"; fi
  vm 'grep -c Xnorelocate /usr/share/tug/android/props || true' > "$out/ksm-$tag-boot.txt" 2>&1
  "$here/rt-ksm-watch.sh" 240 > "$out/ksm-$tag-watch.txt" 2>&1 &
  boot android >> "$out/ksm-$tag-boot.txt" 2>&1; boot gold1 >> "$out/ksm-$tag-boot.txt" 2>&1
  wait_spare_frozen; wait
  settle; sample "android and gold1 idle, spare frozen, $tag" android gold1 > "$out/ksm-$tag-mem.txt" 2>&1
  "$tug" android shell android -- getprop dalvik.vm.extra-opts >> "$out/ksm-$tag-boot.txt" 2>&1
  if [ "$tag" = relocate ]; then vm "echo dalvik.vm.extra-opts=-Xnorelocate >> /usr/share/tug/android/props"; fi ;;
cost)
  stop_all; settle 30; sample "empty VM" > "$out/cost-empty.txt" 2>&1
  boot android > "$out/cost-boot.txt" 2>&1; wait_spare_frozen
  settle; { sample "android idle, spare frozen" android; cgroup_stats "$(spare_slot)"; } > "$out/cost-frozen.txt" 2>&1
  kill_spare; settle; sample "android idle, no spare" android > "$out/cost-one.txt" 2>&1 ;;
open)
  for i in 1 2 3 4 5; do
    close_settings android; sleep 10
    {
      loadfree; before=$(windows); start=$(now)
      "$tug" android shell android -- am start -n com.android.settings/.Settings >/dev/null
      echo "am start returned: $(since "$start") s"
      until [ "$(windows)" -gt "$before" ]; do sleep 0.05; done; echo "am start to Settings window: $(since "$start") s"
      loadfree
    } > "$out/open-$i.txt" 2>&1
  done ;;
five)
  stop_all; boot android > "$out/five-boot.txt" 2>&1; wait_spare_frozen; kill_spare
  for name in f2 f3 f4 f5; do boot "$name" >> "$out/five-boot.txt" 2>&1; "$tug" android freeze "$name"; wait_spare_frozen; kill_spare; done
  settle; sample "one running, four frozen, no spare" android > "$out/five-1-4.txt" 2>&1
  cgroup_stats 0 >> "$out/five-1-4.txt" 2>&1
  [ "$(free | tr -d %)" -ge 25 ] || { echo "Mac under 25% free, stopped" >> "$out/five-1-4.txt"; exit 0; }
  "$tug" android thaw f2; close_settings f2; settle; sample "two running, three frozen, no spare" android f2 > "$out/five-2-3.txt" 2>&1 ;;
*) echo "usage: rt-phase1d.sh handout|thaw|idle|ksm [relocate]|cost|open|five" >&2; exit 2 ;;
esac
echo "$1 done $(date +%T)" >> "$out/steps.txt"
