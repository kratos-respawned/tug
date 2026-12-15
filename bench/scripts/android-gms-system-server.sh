#!/bin/sh
# Boots Android with the stock services.jar and with the patched one; system_server memory 100 s after boot each time.
cd "$(dirname "$0")/../.."
export TUG_HOME=$HOME/.tug-android-gms ADB_PORT=15575 DOCKER_HOST=unix://$HOME/.tug-android-gms/docker.sock
adb=$HOME/Library/Android/sdk/platform-tools/adb
stock=build/android/gms-stock
rm -rf $stock && cp -R guest/android $stock && rm -rf $stock/overlay/system/framework $stock/gms/testapp/build
grep -v 'oat/arm64/services' guest/android/remove > $stock/remove
for run in stock:$stock patched:guest/android stock2:$stock patched2:guest/android; do
  label=${run%%:*}
  ANDROID_DIR=$PWD/${run#*:} spike/android/run.sh session start | grep boot_completed
  $adb disconnect 127.0.0.1:15575 >/dev/null; $adb connect 127.0.0.1:15575 >/dev/null
  sleep 100
  echo "== $label"
  $adb -s 127.0.0.1:15575 shell dumpsys meminfo system | grep -E 'TOTAL PSS|\.jar mmap|\.oat mmap|\.art mmap|\.vdex mmap|Dalvik Heap|Code:'
  $adb -s 127.0.0.1:15575 shell dumpsys meminfo | grep -E 'Used RAM'
done
