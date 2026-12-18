#!/bin/sh
# Phase 1a's sweep: Android on the stock image, then with each memory lever of plan 2.7 added in turn, every one
# booted fresh and measured by measure.sh. Overlay folders for each step go in build/android/levers/.
set -eu
. "$(dirname "$0")/env.sh"
here=$(cd "$(dirname "$0")" && pwd)
guest=$root/guest/android
work=$root/build/android/levers
rm -rf "$work"
mkdir -p "$work/l0" "$work/l1" "$work/l2/overlay/vendor" "$work/l3/overlay/system/system_ext/priv-app"

grep -E '^(persist.waydroid.width|persist.waydroid.height|ro.sf.lcd_density)=' "$guest/props" > "$work/l1/props"
cp "$work/l1/props" "$work/l2/props"
grep '^/.*/SystemUI$' "$guest/remove" > "$work/l2/remove"
cp -R "$guest/overlay/vendor/overlay" "$work/l2/overlay/vendor/"
cp -R "$work/l2/." "$work/l3/"
grep blacklist_apps "$guest/props" >> "$work/l3/props"
grep '^/.*/TrebuchetQuickStep$' "$guest/remove" >> "$work/l3/remove"
cp -R "$guest/overlay/system/system_ext/priv-app/TugHome" "$work/l3/overlay/system/system_ext/priv-app/"

docker volume create android-images >/dev/null
docker run --rm -v android-images:/volume -v "$images":/images:ro alpine sh -c 'cp -u /images/*.img /volume/'

for step in l0-stock:l0 l1-phone:l1 l2-nosysui:l2 l3-home:l3 l4-daemons:guest; do
  label=${step%%:*}
  dir=${step#*:}
  [ "$dir" = guest ] && dir=$guest || dir=$work/$dir
  ANDROID_DIR=$dir "$here/run.sh" session start
  "$here/measure.sh" "sweep-$label"
done
ANDROID_DIR=$guest IMAGES=android-images "$here/run.sh" session start
DROP_CACHES=1 "$here/measure.sh" sweep-l5-datadisk
