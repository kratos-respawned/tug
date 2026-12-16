#!/bin/sh
# Phase 1d run 6: where the Mac's memory goes with several frozen instances. Each setup on a fresh VM, as in run 5,
# with rt-blocks.sh's per-block snapshot after every sample.
#   one        one idle instance, the spare killed
#   five       one running and four frozen, each cold booted with the spare killed before it (run 5's way), then
#              drop_caches and a compaction on the same VM
#   handout    one running and four frozen, each a handed-out spare frozen again, the last spare killed
#   thaw, handout-time   rt-phase1d.sh's thaw and handout timings, from a fresh VM, into $out/<step>[-tag]/
#   handout-ab one VM, eight hand-outs with the per-CPU list floor off and on in turn
# Usage: rt-run6.sh <step> [tag] ; writes <step>[-tag].txt into $out (default bench/results/android-phase1d/run6),
# the raw block files into $raw (default the scratch folder given in $raw, else $out/raw).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=${out:-$root/bench/results/android-phase1d/run6}
raw=${raw:-$out/raw}
mkdir -p "$out" "$raw"
. "$here/rt-phase1d.sh" lib

fresh() {
  docker --context tug-android-rt info >/dev/null 2>&1 && stop_all >/dev/null 2>&1
  if [ -f "$TUG_HOME/tugd.pid" ] && kill "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null; then
    while kill -0 "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null; do sleep 1; done
  fi
  TUG_NO_WINDOW_HOSTS=1 nohup "$root/build/tug/bin/tugd" >> "$out/tugd.log" 2>&1 &
  until docker --context tug-android-rt info >/dev/null 2>&1; do sleep 1; done
  # A tugd stopped from outside keeps its instances marked running and the VM boots them again; the steps
  # below delete their folders, so stop them first.
  stop_all >/dev/null 2>&1 || true
}

frozen_detail() {
  vm "echo zram mm_stat \$(cat /sys/block/zram*/mm_stat)
    for slot in $*; do cd /sys/fs/cgroup/android/slot\$slot; echo slot\$slot frozen \$(cat cgroup.freeze) memory.current \$(cat memory.current) swap \$(cat memory.swap.current)
      grep -E '^(anon|file|kernel|kernel_stack|pagetables|slab|shmem|vmalloc) ' memory.stat | tr '\n' ' '; echo; done
    grep -E 'compact_(stall|fail|success|migrate_scanned|free_scanned|isolated)|pgmigrate_success' /proc/vmstat | tr '\n' ' '; echo"
}

blocks() { echo "== blocks: $1"; "$here/rt-blocks.sh" "$raw/$file-$1"; }

step=$1 file=$1${2:+-$2}
fresh
case $step in
thaw | handout-time)
  out=$out/$file "$here/rt-phase1d.sh" "${step%-time}"; exit ;;
handout-ab)
  # The same VM, the per-CPU list floor off and on in turn, set before the last hand-out's instance stops.
  {
    boot android
    for i in 1 2 3 4 5 6 7 8; do
      fraction=$([ $((i % 2)) = 1 ] && echo 0 || echo 10000)
      vm "echo $fraction > /proc/sys/vm/percpu_pagelist_high_fraction"
      [ $i = 1 ] || { "$tug" android stop "hand$((i - 1))"; vm "rm -rf /var/lib/tug/android/instances/hand$((i - 1))"; }
      wait_spare_frozen; sleep 60
      echo "== hand-out $i, percpu_pagelist_high_fraction $fraction"; "$here/rt-boot.sh" "hand$i"
    done
  } > "$out/$file.txt" 2>&1; exit ;;
esac
{
  echo "== $step${2:+ $2}, fresh VM"; loadfree
  vm 'rm -rf /var/lib/tug/android/instances/[a-z]*'
  case $step in
  one)
    boot android; wait_spare_frozen; kill_spare; settle
    sample "android idle, no spare" android; blocks one ;;
  five)
    boot android; wait_spare_frozen; kill_spare
    for name in f2 f3 f4 f5; do boot "$name"; "$tug" android freeze "$name"; wait_spare_frozen; kill_spare; done
    settle; sample "one running, four frozen, no spare" android; blocks five
    frozen_detail $(for name in f2 f3 f4 f5; do slot_of "$name"; done)
    vm 'sync; echo 3 > /proc/sys/vm/drop_caches; echo 1 > /proc/sys/vm/compact_memory'; sleep 30
    sample "the same VM after drop_caches and a compaction, 30 s" android; blocks five-dropped ;;
  handout)
    boot android
    for name in f2 f3 f4 f5; do wait_spare_frozen; boot "$name"; "$tug" android freeze "$name"; done
    wait_spare_frozen; kill_spare
    settle; sample "one running, four frozen handed-out spares, no spare" android; blocks handout
    frozen_detail $(for name in f2 f3 f4 f5; do slot_of "$name"; done) ;;
  esac
  loadfree
} > "$out/$file.txt" 2>&1
