#!/bin/sh
# Restarts the phase 2 dev tugd on the root disk $1: `new` is build/guest/rootfs.img (phase 2), `old` is
# build/guest/rootfs-before.img. tugd clones build/tug/share/tug/rootfs.img into its home at each start.
# Waits for Android's boot, then prints the window mode of a task started with a plain `am start` of Settings.
# Run the window host (Stage) against the new session afterwards. Usage: rt-swap-disk.sh old|new
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
tug="$root/build/tug/bin/tug"
case $1 in new) from=rootfs.img ;; old) from=rootfs-before.img ;; *) echo "usage: rt-swap-disk.sh old|new" >&2; exit 2 ;; esac
pid=$(cat "$TUG_HOME/tugd.pid" 2>/dev/null || true)
if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
  "$tug" stop >/dev/null 2>&1 || kill "$pid"
  while kill -0 "$pid" 2>/dev/null; do sleep 1; done
fi
rm -f "$root/build/tug/share/tug/rootfs.img"
cp -c "$root/build/guest/$from" "$root/build/tug/share/tug/rootfs.img"
md5 -q "$root/build/tug/share/tug/rootfs.img"
TUG_NO_WINDOW_HOSTS=1 perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' "$root/build/tug/bin/tugd" >> "${tugdlog:-/dev/null}" 2>&1 < /dev/null &
until "$tug" android list >/dev/null 2>&1; do sleep 1; done
tries=0
until [ "$("$tug" android shell android -- getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do sleep 1; tries=$((tries + 1)); [ $tries -lt 120 ] || { echo "no boot"; exit 1; }; done
"$tug" android shell android -- am force-stop com.android.settings
sleep 2
"$tug" android shell android -- am start -n com.android.settings/.Settings >/dev/null
sleep 3
"$tug" android shell android -- sh -c 'dumpsys activity activities | grep -E "^  \* Task\{.*type=standard"'
"$tug" android shell android -- sh -c 'getprop persist.wm.debug.caption_on_shell; ls /vendor/etc/display_settings.xml /data/system/display_settings.xml 2>&1'
