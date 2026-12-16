#!/bin/sh
# Run 7: does Settings, opened right after sys.boot_completed, always get its window? Each round on a fresh VM:
#   android   cold boot
#   f2 f3 f4  cold boots, each with the one before frozen and the spare killed first (run 6's five)
#   h5        takes the frozen spare (a hand-out)
# Every boot runs rt-boot.sh with rt-window-watch.py logging each change of the window list. On a miss it saves,
# before anything is torn down, the window list, dumpsys, logcat, the settings Settings needs and the logs.
# Usage: rt-window-loop.sh <rounds> [notemplate|first] ; notemplate moves the image's /data template aside before
# each round, so its first boot is the image's first; first does the same and boots only android. Writes into
# $out (default bench/results/android-phase1d/run7).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
out=${out:-$root/bench/results/android-phase1d/run7}
. "$here/rt-phase1d.sh" lib
mkdir -p "$out/boots"

fresh() {
  docker --context tug-android-rt info >/dev/null 2>&1 && stop_all >/dev/null 2>&1
  if [ -f "$TUG_HOME/tugd.pid" ] && kill "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null; then
    while kill -0 "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null; do sleep 1; done
  fi
  TUG_NO_WINDOW_HOSTS=1 nohup "$root/build/tug/bin/tugd" >> "$out/tugd.log" 2>&1 &
  until docker --context tug-android-rt info >/dev/null 2>&1; do sleep 1; done
  stop_all >/dev/null 2>&1 || true
  vm 'rm -rf /var/lib/tug/android/instances/[a-z]*'
}

evidence() {
  dir=$out/miss-$round-$1; mkdir -p "$dir"
  "$tug" app windows --json > "$dir/windows.json" 2>&1
  "$tug" android list --json > "$dir/list.json" 2>&1
  for setting in "global device_provisioned" "secure user_setup_complete"; do
    echo "$setting $("$tug" android shell "$1" -- settings get $setting 2>&1)"
  done > "$dir/settings.txt"
  "$tug" android shell "$1" -- dumpsys activity activities > "$dir/activities.txt" 2>&1
  "$tug" android shell "$1" -- dumpsys window windows > "$dir/window.txt" 2>&1
  "$tug" android shell "$1" -- logcat -d -b all -v threadtime > "$dir/logcat.txt" 2>&1
  tail -n 100 "$out/tugd.log" > "$dir/tugd.txt"
  tail -n 2000 "$TUG_HOME/console.log" > "$dir/console.txt"
  vm "ps -eo pid,ppid,etime,args | grep -E 'tug-agent|tug-compositor' | grep -v grep; ls -la /run/tug/gui" > "$dir/vm.txt" 2>&1
}

try() {
  name=$1 kind=$2 file=$out/boots/$round-$1
  python3 -I "$here/rt-window-watch.py" "$tug" > "$file.windows" 2>&1 &
  watcher=$!
  if "$here/rt-boot.sh" "$name" > "$file.txt" 2>&1; then result=ok; else result=miss; evidence "$name"; fi
  kill "$watcher"
  echo "$(date +%T) round $round $name $kind $result $(sed -n 's/^start to the first window (Settings): //p' "$file.txt")" | tee -a "$out/loop.txt"
  close_settings "$name" >/dev/null 2>&1 || true
}

[ "$1" = lib ] && return
rounds=$1 template=${2:-}
for round in $(seq "$rounds"); do
  fresh
  [ "$template" = notemplate ] || [ "$template" = first ] && vm 'cd /var/lib/tug/android/templates && for t in *; do case $t in *.aside) ;; *) rm -rf "$t.aside"; mv "$t" "$t.aside" ;; esac; done'
  try android cold
  [ "$template" = first ] && continue
  wait_spare_frozen; kill_spare
  for name in f2 f3 f4; do
    try "$name" cold
    "$tug" android freeze "$name"; wait_spare_frozen
    [ "$name" = f4 ] || kill_spare
  done
  try h5 handout
done
