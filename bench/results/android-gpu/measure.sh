#!/bin/sh
# One measured pass on a booted Android: idle, Settings cold start, CPU idle and scroll, one app, three apps.
# Usage: measure-gpu.sh <prefix gpu|sw>
set -u
p=$1
cd /Users/kratos/hehe/tug-android-gpu/bench/results/android-gpu
export TUG_HOME=$HOME/.tug-android-gpu DOCKER_HOST=unix://$HOME/.tug-android-gpu/docker.sock ADB_PORT=15585
ADB="$HOME/Library/Android/sdk/platform-tools/adb -s 127.0.0.1:15585"
$HOME/Library/Android/sdk/platform-tools/adb connect 127.0.0.1:15585 >/dev/null
sleep 60
sh snapshot.sh $p-idle
$ADB shell settings put global device_provisioned 1
$ADB shell settings put secure user_setup_complete 1
for i in 1 2 3; do $ADB shell am force-stop com.android.settings; sleep 3; $ADB shell am start -W -n com.android.settings/.Settings | grep -E "TotalTime|WaitTime"; sleep 3; done > $p-cold-start.txt
sleep 54
sh snapshot.sh $p-one-app
$ADB shell dumpsys meminfo > $p-one-app/dumpsys-meminfo.txt
for mode in idle scroll scroll; do python3 -I ../../../spike/android/cpu.py /private/tmp/claude-501/s/454202727039/scratchpad/gpu/h.sock $mode 10; done > $p-cpu.jsonl
$ADB shell am start -n com.android.documentsui/.LauncherActivity >/dev/null
sleep 5
$ADB shell am start -n org.fdroid.fdroid/org.fdroid.IconActivity >/dev/null
sleep 60
sh snapshot.sh $p-three-apps
$ADB shell dumpsys meminfo > $p-three-apps/dumpsys-meminfo.txt
echo done
