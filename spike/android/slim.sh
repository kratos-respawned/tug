#!/bin/sh
# One slimming pass over the running Android: disables apps a development device does not need, caps cached
# processes, and prints what Android accepted. Restart Android afterwards (run.sh) to measure.
set -u
. "$(dirname "$0")/env.sh"
shell() { "$adb" -s 127.0.0.1:$adb_port shell "$@"; }
for package in \
  com.android.launcher3 com.android.dialer com.android.messaging com.android.contacts com.android.calendar \
  org.lineageos.etar org.lineageos.eleven org.lineageos.twelve com.android.gallery3d org.lineageos.glimpse \
  org.lineageos.aperture com.android.camera2 com.android.email org.lineageos.jelly com.android.printspooler \
  com.android.bluetooth com.android.nfc com.android.phone com.android.server.telecom com.android.smspush \
  com.android.wallpaper.livepicker com.android.deskclock org.lineageos.recorder org.lineageos.audiofx \
  com.stevesoltys.seedvault org.calyxos.backup.contacts com.android.dynsystem org.lineageos.waydroidupdater \
  com.android.providers.calendar com.android.calllogbackup com.android.managedprovisioning \
  com.android.onetimeinitializer com.android.statementservice com.android.musicfx com.android.egg; do
  shell pm list packages | grep -qx "package:$package" || { echo "$package: not installed"; continue; }
  echo "$package: $(shell pm disable-user --user 0 "$package" 2>&1 | tr -d '\r')"
done
shell device_config put activity_manager max_cached_processes 4
echo "max_cached_processes: $(shell device_config get activity_manager max_cached_processes | tr -d '\r')"
