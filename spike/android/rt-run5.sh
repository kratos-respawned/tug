#!/bin/sh
# Phase 1d run 5: each setup on a fresh VM (the dev tugd restarted), because hostMemoryBytes keeps pages the guest
# touched earlier in its life.
#   frozen     one idle instance and the frozen spare, its detail (what the spare's cgroup and zram hold), then the
#              same VM with the spare killed
#   one        one idle instance, the spare killed
#   two        two idle instances, the spare killed
#   five       one running and four frozen, the spare killed
# Usage: rt-run5.sh <step> [tag] ; writes <step>[-tag].txt into $out (default bench/results/android-phase1d/run5).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=${out:-$root/bench/results/android-phase1d/run5}
. "$here/rt-phase1d.sh" lib

fresh() {
  docker --context tug-android-rt info >/dev/null 2>&1 && stop_all >/dev/null 2>&1
  if [ -f "$TUG_HOME/tugd.pid" ] && kill "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null; then
    while kill -0 "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null; do sleep 1; done
  fi
  TUG_NO_WINDOW_HOSTS=1 nohup "$root/build/tug/bin/tugd" >> "$out/tugd.log" 2>&1 &
  until docker --context tug-android-rt info >/dev/null 2>&1; do sleep 1; done
}

frozen_detail() {
  vm "uname -r; cat /sys/block/zram*/comp_algorithm; echo zram mm_stat \$(cat /sys/block/zram*/mm_stat)
    for slot in $*; do cd /sys/fs/cgroup/android/slot\$slot; echo slot\$slot frozen \$(cat cgroup.freeze) memory.current \$(cat memory.current) swap \$(cat memory.swap.current)
      grep -E '^(anon|file|kernel|kernel_stack|pagetables|slab|shmem|file_mapped|unevictable|percpu|sock|vmalloc) ' memory.stat | tr '\n' ' '; echo; done
    grep -E 'MemTotal|MemFree|MemAvailable|^Cached|AnonPages|Shmem:|Slab|PageTables|SwapTotal|SwapFree' /proc/meminfo"
}

step=$1 file=$1${2:+-$2}
fresh
{
  echo "== $step${2:+ $2}, fresh VM"; loadfree
  vm 'rm -rf /var/lib/tug/android/instances/second /var/lib/tug/android/instances/t1 /var/lib/tug/android/instances/f[2-5]'
  case $step in
  frozen)
    boot android; wait_spare_frozen; settle
    sample "android idle, spare frozen" android; frozen_detail "$(spare_slot)"
    kill_spare; settle; sample "the same VM, spare killed" android ;;
  one)
    boot android; wait_spare_frozen; kill_spare; settle
    sample "android idle, no spare" android ;;
  two)
    boot android; wait_spare_frozen; boot second; wait_spare_frozen; kill_spare; settle
    sample "android and second idle, no spare" android second ;;
  five)
    boot android; wait_spare_frozen; kill_spare
    for name in f2 f3 f4 f5; do boot "$name"; "$tug" android freeze "$name"; wait_spare_frozen; kill_spare; done
    settle; sample "one running, four frozen, no spare" android
    frozen_detail $(for name in f2 f3 f4 f5; do slot_of "$name"; done) ;;
  esac
  loadfree
} > "$out/$file.txt" 2>&1
