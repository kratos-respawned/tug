#!/bin/sh
# Does a file mapped through a DAX share cost the guest page cache, and does macOS charge its pages to tugd?
# Maps and reads a 512 MiB file of random bytes in the waydroid container twice: through the frames share with
# DAX, then through the /Users share without it, and samples both sides before, while mapped and after.
# Usage: dax-account.sh <output file>
set -eu
. "$(dirname "$0")/env.sh"
out=$1
pid=$(cat "$TUG_HOME/tugd.pid")
frames=$(getconf DARWIN_USER_TEMP_DIR)tug-frames-tug-android
plain=$root/build/android/dax-test
mkdir -p "$plain"
sample() {
  {
    echo "== $1"
    "$tug" status --json | python3 -I -c 'import json, sys; s = json.load(sys.stdin)["status"]; print("hostMemoryBytes MiB", s["hostMemoryBytes"] >> 20)'
    footprint "$pid" | grep -E "phys_footprint:" | head -1
    vmmap --summary "$pid" 2>/dev/null | grep -E "^Physical footprint:|^TOTAL|mapped file" | head -4
    docker exec waydroid sh -c 'grep -E "^(Cached|Mapped|MemFree):" /proc/meminfo' | tr '\n' ' '
    echo
  } >> "$out"
}
hold() { (sleep 25) | docker exec -i waydroid python3 /spike/dax-probe.py "$1" >> "$out" & }

[ -f "$frames/big" ] || dd if=/dev/urandom of="$frames/big" bs=1m count=512 2>/dev/null
[ -f "$plain/big" ] || cp "$frames/big" "$plain/big"
docker exec waydroid sh -c 'mkdir -p /mnt/frames /mnt/users
  mountpoint -q /mnt/frames || mount -t virtiofs -o dax=always frames /mnt/frames
  mountpoint -q /mnt/users || mount -t virtiofs users /mnt/users'
docker exec waydroid sh -c 'grep -E "frames|users" /proc/mounts' >> "$out"

sample "before, DAX"
hold /mnt/frames/big
sleep 15
sample "mapped and read through the DAX share"
wait
sleep 5
sample "after unmapping, DAX"

sample "before, /Users share"
hold "/mnt/users${plain#/Users}/big"
sleep 15
sample "mapped and read through the /Users share"
wait
sleep 5
sample "after unmapping, /Users share"
