#!/bin/sh
# Baseline: cold boot of the AVD pb_kiosk to sys.boot_completed, then the emulator's memory on the Mac after a minute.
# Headless, silent, read-only, on its own port; stops only the emulator it started.
set -eu
sdk=$HOME/Library/Android/sdk
adb=$sdk/platform-tools/adb
serial=emulator-5600
now() { python3 -I -c 'import time; print(f"{time.time():.2f}")'; }
echo "load $(sysctl -n vm.loadavg)"
start=$(now)
"$sdk/emulator/emulator" -avd pb_kiosk -port 5600 -no-window -no-audio -no-boot-anim -no-snapshot-load -no-snapshot-save -read-only \
  > "${1:-/dev/null}" 2>&1 &
"$adb" -s $serial wait-for-device
until [ "$("$adb" -s $serial shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do sleep 0.5; done
python3 -I -c 'import sys, time; print(f"cold boot to sys.boot_completed: {time.time() - float(sys.argv[1]):.1f} s")' "$start"
echo "load $(sysctl -n vm.loadavg)"
sleep 60
qemu=$(pgrep -f "qemu-system.*-port 5600|qemu-system.*pb_kiosk.*5600" | head -1)
footprint "$qemu" | grep -E "Footprint|phys_footprint"
"$adb" -s $serial shell dumpsys meminfo | grep -E "Total RAM|Used RAM|Free RAM"
"$adb" -s $serial emu kill
