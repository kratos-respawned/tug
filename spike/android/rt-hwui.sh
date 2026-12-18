#!/bin/sh
# HWUI's renderer in a running GPU instance: Settings' cold start (5 x `am start -W`), then 10 s of swipes on Settings
# with Android's frame times (dumpsys gfxinfo), then the Mac after 100 s idle and a compaction.
# Usage: rt-hwui.sh <skiagl|skiavk> [instance]; writes into $out.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
tug="$here/../../build/tug/bin/tug"
renderer=$1 name=${2:-android}
out=${out:?}
mkdir -p "$out"
sh() { "$tug" android shell "$name" -- sh -c "$1"; }
vm() { docker --context "${TUG_CONTEXT:-tug-android-rt}" run --rm --privileged --pid=host alpine:latest nsenter -t 1 -m -p sh -c "$1"; }
loadfree() { echo "load $(sysctl -n vm.loadavg) free $(memory_pressure | sed -n 's/.*free percentage: //p')"; }
sh "setprop debug.hwui.renderer $renderer; am force-stop com.android.settings"
{
  for i in 1 2 3 4 5; do
    sh "am force-stop com.android.settings"; sleep 3; loadfree
    sh "am start -W -n com.android.settings/.Settings" | grep -E "TotalTime"
    sleep 3
  done
} > "$out/hwui-$renderer-cold-start.txt" 2>&1
{
  loadfree
  sh "dumpsys gfxinfo com.android.settings reset >/dev/null; end=\$((\$(date +%s) + 10)); while [ \$(date +%s) -lt \$end ]; do input swipe 270 1800 270 600 250; input swipe 270 600 270 1800 250; done; dumpsys gfxinfo com.android.settings" |
    grep -E "Pipeline|Total frames|Janky|percentile|Number "
  loadfree
} > "$out/hwui-$renderer-scroll.txt" 2>&1
sleep 100; vm 'echo 1 > /proc/sys/vm/compact_memory'; sleep 15
"$here/rt-mac-sample.sh" > "$out/hwui-$renderer-mac.txt" 2>&1
