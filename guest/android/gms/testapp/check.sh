#!/bin/sh
# Runs the test app against the Play services stub and prints what happened, step by step.
# Usage: check.sh <adb-address>, with DOCKER_HOST on the dev tugd: killing the app's process as low memory would needs
# root, which Waydroid's adb does not give, so it goes through the waydroid container.
set -u
here=$(cd "$(dirname "$0")" && pwd)
adb=${ADB:-$(command -v adb || echo "$HOME/Library/Android/sdk/platform-tools/adb")}
device=$1
a() { "$adb" -s "$device" "$@"; }
gms() { a shell 'ps -A -o PID,RSS,NAME' | grep -w com.google.android.gms || echo "no com.google.android.gms process"; }
log() { a logcat -d -s 'TugGmsTest:*' 'TugGms:*' 'GooglePlayServicesUtil:*' 'GoogleApiManager:*' 'DynamiteModule:*' | grep -v '^-'; }
kill_app() { docker exec waydroid lxc-attach -P /var/lib/waydroid/lxc -n waydroid --clear-env -- /system/bin/sh -c 'kill -9 $(pidof dev.tug.gmstest)'; sleep 1; }
home() { a shell am start -W -a android.intent.action.MAIN -c android.intent.category.HOME >/dev/null; sleep 1; }
step() { echo; echo "## $(date +%H:%M:%S) $1"; }

a install -r "$here/build/outputs/apk/debug/gmstest-debug.apk" >/dev/null
a shell pm clear dev.tug.gmstest >/dev/null
step "before: Play services at rest"
gms

step "Firebase path: availability and FirebaseMessaging.getToken()"
a logcat -c
a shell am start -W -n dev.tug.gmstest/.MainActivity | grep TotalTime
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pid=$(a shell pidof com.google.android.gms | tr -d '\r')
  [ -n "$pid" ] && break
  sleep 0.2
done
echo "stub during the call:"
a shell dumpsys meminfo com.google.android.gms | grep -E 'TOTAL PSS|TOTAL RSS|TOTAL:|Native Heap|Dalvik Heap|^ *Java Heap|^ *Code' | head -8
sleep 3
log
step "10 s after the call"
sleep 7
gms

step "bare token requests: TOKEN_REQUEST broadcast and REGISTER startService"
a logcat -c
a shell am start -W -S -n dev.tug.gmstest/.MainActivity --es check raw | grep TotalTime
# After pm clear, starting the stub's process waits on StorageManagerService timeouts in this image (about 30 s).
for waited in $(seq 60); do a logcat -d -s 'TugGmsTest:*' | grep -q 'raw reply' && break; sleep 1; done
echo "waited ${waited} s for the reply"
log

push() { "$here/../push.sh" "$device" dev.tug.gmstest "$1"; echo "push.sh exit $?"; }
received() { sleep 3; a logcat -d -s 'TugGmsTest:*' 'TugGms:*' | grep -v '^-'; a logcat -c; }
a shell pm grant dev.tug.gmstest android.permission.POST_NOTIFICATIONS

step "push, app in the foreground: data, then a notification message"
a shell am start -W -n dev.tug.gmstest/.MainActivity | grep TotalTime
sleep 2
a logcat -c
push '{"data":{"title":"hello from tug","note":"it'"'"'s \"quoted\", with spaces"}}'
push '{"message":{"token":"ignored","notification":{"title":"Foreground title","body":"Foreground body"},"data":{"kind":"fg"}}}'
received

step "push, app in the background with its process killed (not force-stopped), then a notification message to the live background app"
home
kill_app
a shell pidof dev.tug.gmstest || echo "no dev.tug.gmstest process"
push '{"data":{"kind":"bg-data"}}'
received
kill_app
a shell pidof dev.tug.gmstest || echo "no dev.tug.gmstest process"
push '{"notification":{"title":"Background title","body":"Background body"},"data":{"kind":"bg-notification"}}'
received
home
push '{"notification":{"title":"Live background title","body":"Live background body"},"data":{"kind":"bg-live-notification"}}'
received
echo "notifications posted by dev.tug.gmstest:"
a shell dumpsys notification --noredact | grep -E 'pkg=dev.tug.gmstest|android.title=|android.text=' | grep -A2 'pkg=dev.tug.gmstest'

step "push to the force-stopped app"
a shell am force-stop dev.tug.gmstest
push '{"data":{"kind":"stopped"}}'
received

step "signatures Android reports (dev.tug.spooftest is a debug-signed app asking to spoof)"
a install -r "$here/build/outputs/apk/debug/spooftest.apk" >/dev/null
a shell dumpsys package dev.tug.spooftest | grep 'FAKE_PACKAGE_SIGNATURE: granted'
a shell am start -W -S -n dev.tug.gmstest/.MainActivity --es check signatures | grep TotalTime
received

step "location and maps"
a shell pm grant dev.tug.gmstest android.permission.ACCESS_COARSE_LOCATION
a logcat -c
a shell am start -W -S -n dev.tug.gmstest/.MainActivity --es check location | grep TotalTime
sleep 10
log | cut -c1-400

step "10 s later"
sleep 10
gms
