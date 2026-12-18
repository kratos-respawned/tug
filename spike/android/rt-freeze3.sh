#!/bin/sh
# Phase 2 cost, item 4: freeze and thaw with three windows open, on the phase 2 disk (run after rt-swap-disk.sh new and
# with a window host attached to the session through Stage). One VM, no spare:
#   frozen idle      android booted, no app open, frozen, settled, sampled
#   running, three   thawed, Settings, Settings search and the LineageOS logo opened, 60 s settle, sampled
#   freeze three     freeze timed, settled as the other samples, sampled; windows and the cgroup listed
#   thaw three       thaw timed; windows listed; input order and focus (rt-order.sh) printed
# The clicks of the last step are made through Stage; rt-freeze3.sh clicks leaves the logcat marker to read them.
# Usage: out=<dir> rt-freeze3.sh run ; writes into $out.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/rt-phase1d.sh" lib
apps="com.android.settings/.Settings com.android.settings.intelligence/.search.SearchActivity org.lineageos.lineageparts/.logo.PlatLogoActivity"
slot=$(slot_of android)
android() { "$tug" android shell android -- "$@"; }
{
  loadfree; kill_spare
  android sh -c 'am force-stop com.android.settings; am force-stop org.lineageos.lineageparts; am force-stop com.android.settings.intelligence'
  "$tug" android freeze android; settle
  sample "frozen idle, no spare"; cgroup_stats "$slot"
  "$tug" android thaw android; sleep 5
  for app in $apps; do
    before=$(windows); android am start -n "$app" >/dev/null
    until [ "$(windows)" -gt "$before" ]; do sleep 0.1; done
  done
  sleep 60; vm 'echo 1 > /proc/sys/vm/compact_memory'; sleep 15
  sample "running, three apps open" android; "$tug" app windows; "$here/rt-order.sh"
  start=$(now); "$tug" android freeze android; echo "freeze command: $(since "$start") s"
  settle; sample "frozen, three apps open, no spare"; cgroup_stats "$slot"; "$tug" app windows
  loadfree; start=$(now); "$tug" android thaw android; echo "thaw command: $(since "$start") s"
  sleep 1; "$tug" app windows; echo "windows $(windows)"; "$here/rt-order.sh"
  loadfree
} 2>&1
