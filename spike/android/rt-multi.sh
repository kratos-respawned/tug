#!/bin/sh
# Phase 1b's several-instance memory run on the dev tugd, with android, android2 and android3 booted and idle:
# three with KSM, three without, two without, two with, then both frozen, and ksmd's CPU. Each step waits for
# memory to settle, compacts the VM's memory as phase 1a did, then measures with rt-mem.sh.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
tug="$here/../../build/tug/bin/tug"
vm() { docker --context "${TUG_CONTEXT:-tug-android-rt}" run --rm --privileged --pid=host alpine:latest nsenter -t 1 -m -p sh -c "$1"; }
settle() { sleep "${1:-100}"; vm 'echo 1 > /proc/sys/vm/compact_memory'; sleep 15; }
ksmd_cpu() { vm 'set -- $(cut -d" " -f14,15 /proc/$(pidof ksmd)/stat); a=$(($1 + $2)); sleep 30; set -- $(cut -d" " -f14,15 /proc/$(pidof ksmd)/stat); echo "ksmd CPU over 30 s: $(( ($1 + $2 - a) * 100 / 3000 ))% of one core"'; }
step() { echo "== $1"; shift; "$here/rt-mem.sh" "$@"; }

settle; step "three idle, KSM on" android android2 android3; ksmd_cpu
vm 'echo 2 > /sys/kernel/mm/ksm/run'; settle 30; step "three idle, KSM off (unmerged)" android android2 android3
"$tug" android stop android3; settle 30; step "two idle, KSM off" android android2
vm 'echo 1 > /sys/kernel/mm/ksm/run'; settle; step "two idle, KSM on" android android2; ksmd_cpu
"$tug" android freeze android2; settle 30; step "android2 frozen, android idle" android
"$tug" android stop android2; settle 30; step "one idle, KSM on" android
