#!/bin/sh
# Starts Android on the dev tugd from nothing and times it: docker run, Waydroid's container manager, a session on
# the Tug app session's Wayland socket, then sys.boot_completed and the first Android window Tug reports.
# Usage: run.sh [show-full-ui | session start]; session start boots Android with no window. GPU=1 draws with Zink
# and Venus (spike/android/gpu, Mesa from gpu/build-mesa.sh) on a tugd started with TUG_GPU=venus; GPU=angle draws GLES with
# ANGLE on Venus instead, buffers still from the GBM on Zink. IMAGES may name a Docker volume holding the images,
# ANDROID_DIR another overlay folder than guest/android. TREE=1 boots /system and /vendor from the DAX share tree.sh
# filled instead of the images.
# Opens no window host; with TUG_NO_WINDOW_HOSTS=1 on the dev tugd the tester opens it through Stage.
set -eu
. "$(dirname "$0")/env.sh"
now() { python3 -I -c 'import time; print(f"{time.time():.2f}")'; }
since() { python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.2f}")' "$1" "$(now)"; }
echo "load $(sysctl -n vm.loadavg)"
docker rm -f waydroid >/dev/null 2>&1 || true
start=$(now)
docker run -d --name waydroid --privileged --label tug.gui=true \
  -v "${IMAGES:-$images}":/etc/waydroid-extra/images:ro -v "$root/spike/android":/spike:ro -v "${ANDROID_DIR:-$root/guest/android}":/android:ro \
  -v waydroid-var:/var/lib/waydroid -v waydroid-home:/home ${GPU:+-v "$root/build/android/mesa":/mesa:ro} \
  -p 127.0.0.1:$adb_port:$adb_port tug-waydroid sleep infinity >/dev/null
[ -z "${TREE:-}" ] || docker exec waydroid /spike/tree-mount.sh
docker exec -e GPU="${GPU:-}" waydroid /spike/inside.sh
manager=$(now)
docker exec -d waydroid sh -c "/spike/as-dev.sh ${*:-show-full-ui} > /var/log/waydroid-session.log 2>&1"
getprop() { docker exec waydroid lxc-attach -P /var/lib/waydroid/lxc -n waydroid --clear-env -- /system/bin/getprop "$1" 2>/dev/null | tr -d '\r'; }
windows() { "$tug" app windows --json | python3 -I -c 'import json, sys; print(sum(len(s["windows"]) for s in json.load(sys.stdin)))'; }
tries=0
until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 0.2; tries=$((tries + 1)); [ $tries -lt 600 ] || { echo "no boot after 120 s"; exit 1; }; done
echo "docker run to sys.boot_completed: $(since "$start") s; session start to it: $(since "$manager") s"
if [ "${*:-show-full-ui}" = show-full-ui ]; then
  until [ "$(windows)" -gt 0 ]; do sleep 0.2; done
  echo "docker run to the first Android window in the compositor: $(since "$start") s"
fi
echo "load $(sysctl -n vm.loadavg)"
"$tug" app windows
docker exec -d waydroid sh -c "socat TCP-LISTEN:$adb_port,fork,reuseaddr TCP:\$(waydroid status | sed -n 's/^IP address:[[:space:]]*//p'):5555"
