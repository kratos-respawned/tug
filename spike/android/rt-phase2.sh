#!/bin/sh
# Phase 2 runs on the dev tugd, with a window host attached to the instance's session (opened through Stage):
#   open <how>    5 x Settings' cold start in the running instance `android`, `am start` to its window
#   three <how>   Settings, the LineageOS logo and Settings search opened one after another, the Mac's cost and the window count
#                 after each, 60 s and a compaction after the window
# <how> names the run: `plain` is `am start` of the app (on the phase 2 disk, a freeform task the size of the
# display). Writes into $out (default bench/results/android-phase2/<how>).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
how=$2
out=${out:-$here/../../bench/results/android-phase2/$how}
. "$here/rt-phase1d.sh" lib
mkdir -p "$out"
apps="com.android.settings/.Settings org.lineageos.lineageparts/.logo.PlatLogoActivity com.android.settings.intelligence/.search.SearchActivity"
start_app() {
  case $how in
  plain) "$tug" android shell android -- am start -n "$1" >/dev/null ;;
  esac
}
stop_apps() { "$tug" android shell android -- sh -c 'am force-stop com.android.settings; am force-stop org.lineageos.lineageparts; am force-stop com.android.settings.intelligence'; }
host() {
  pid=$(pgrep -f 'Tug Linux App RT.app/Contents/MacOS/tugapp' | head -1)
  echo "window host footprint $(footprint "$pid" 2>/dev/null | sed -n 's/.*Footprint: \([0-9.]* [MKG]B\).*/\1/p')"
}
opened() {
  before=$(windows); start=$(now)
  start_app "$1"
  until [ "$(windows)" -gt "$before" ]; do sleep 0.05; [ "$(since "$start" | cut -d. -f1)" -lt 20 ] || { echo "no new window after 20 s"; return; }; done
  echo "am start to the window of $1: $(since "$start") s"
}
case $1 in
open)
  for i in 1 2 3 4 5; do
    stop_apps; sleep 10
    { loadfree; opened com.android.settings/.Settings; loadfree; } > "$out/open-$i.txt" 2>&1
  done ;;
three)
  stop_apps; settle 60
  { sample "no app open" android; host; "$tug" app windows; } > "$out/three-0.txt" 2>&1
  n=0
  for app in $apps; do
    n=$((n + 1))
    { loadfree; opened "$app"; settle 60; sample "after app $n" android; host; "$tug" app windows; } > "$out/three-$n.txt" 2>&1
  done ;;
*) echo "usage: rt-phase2.sh open|three plain" >&2; exit 2 ;;
esac
echo "$1 $how done $(date +%T)" >> "$out/steps.txt"
