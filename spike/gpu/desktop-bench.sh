#!/bin/sh
# Runs in the desktop guest as tug over ssh: glmark2-wayland off-screen and vkmark headless at one size, on Zink over
# Venus and on software rendering (llvmpipe, lavapipe). Full logs in ~/results in the guest.
# Usage: sh desktop-bench.sh <WxH> [gl|vk]
set -u
size=$1
export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0
out=$HOME/results
mkdir -p "$out"
run() { name=$1; shift; echo "== $name $size"; "$@" 2>&1 | tee "$out/$name-$size.log" | grep -E "Score|renderer|deviceName|^=|Error|error" ; }
case "${2:-gl}" in
gl)
  run glmark2-zink env MESA_LOADER_DRIVER_OVERRIDE=zink glmark2-wayland --off-screen -s "$size"
  run glmark2-soft env LIBGL_ALWAYS_SOFTWARE=1 glmark2-wayland --off-screen -s "$size"
  ;;
vk)
  run vkmark-venus vkmark --winsys headless -s "$size"
  run vkmark-lavapipe env VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.aarch64.json vkmark --winsys headless -s "$size"
  ;;
esac
