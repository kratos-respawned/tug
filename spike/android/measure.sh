#!/bin/sh
# Memory of a booted Android at idle and with Settings open, as phase 0 measured it: idle 100 s after boot,
# Settings 60 s after it opened. Usage: measure.sh <label>; writes mem-<label>-idle and mem-<label>-settings
# under bench/results/android-phase1a/, each also after compacting the guest's memory (-compact).
# DROP_CACHES=1 drops the guest's page cache once boot completes.
set -eu
. "$(dirname "$0")/env.sh"
export RESULTS=${RESULTS:-android-phase1a}
# Free memory the guest has scattered in small pieces is not reported back to the Mac until it is compacted.
compact() { docker run --rm --privileged alpine sh -c 'echo 1 > /proc/sys/vm/compact_memory'; sleep 40; }
"$adb" disconnect 127.0.0.1:$adb_port >/dev/null 2>&1 || true
until "$adb" -s 127.0.0.1:$adb_port shell true 2>/dev/null; do "$adb" connect 127.0.0.1:$adb_port >/dev/null; sleep 2; done
[ -z "${DROP_CACHES:-}" ] || docker run --rm --privileged alpine sh -c 'echo 1 > /proc/sys/vm/drop_caches'
sleep 100
"$(dirname "$0")/mem.sh" "$1-idle"
compact
"$(dirname "$0")/mem.sh" "$1-idle-compact"
docker exec waydroid /spike/as-dev.sh app launch com.android.settings
sleep 60
"$(dirname "$0")/mem.sh" "$1-settings"
compact
"$(dirname "$0")/mem.sh" "$1-settings-compact"
