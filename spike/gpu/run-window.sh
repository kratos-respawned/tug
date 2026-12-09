#!/bin/sh
# Prepares the VM folder, builds the window app and opens it.
# Usage: run-window.sh [cube|soft|input|weston|idle] [kosmickrisp|moltenvk] [fork|upstream]
# fork (the default) runs on steamac's virglrenderer and its libkrun from $S/out-fork, which opens the driver
# by path; only the fork gives Venus the dma-buf and modifier emulation Zink needs.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
O=$S/out
vm=$S/vm
mode=${1:-cube}
driver=${2:-kosmickrisp}
renderer=${3:-fork}
rootfs=${ROOTFS:-/Users/kratos/hehe/tug-integration/build/guest/rootfs.img}
app=$S/TugGpuSpike.app
. "$here/prepare-vm.sh"
[ -f "$vm/share/fedora-kms.tar" ] || { docker --context tug build -q -t tugspike/fedora-kms:44 "$here/fedora-kms" && docker --context tug save tugspike/fedora-kms:44 -o "$vm/share/fedora-kms.tar"; }
swift build -c release --package-path "$here/window" -Xcc -I"$S/libkrun/include" \
  -Xlinker -L"$O/lib" -Xlinker -rpath -Xlinker "$O/lib"
mkdir -p "$app/Contents/MacOS"
cp "$here/window/Info.plist" "$app/Contents/"
cp "$here/window/.build/release/TugGpuSpike" "$app/Contents/MacOS/"
codesign --force --sign - --entitlements "$here/../../tugd.entitlements" "$app"
echo "$mode" > "$vm/share/mode"
rm -rf "$vm/console.log" "$vm/share/results"
mkdir -p "$vm/share/results"
libraries=$O/lib
[ "$renderer" = fork ] && libraries=$S/out-fork/lib:$O/lib
driver_dylib=$O/lib/libvulkan_kosmickrisp.dylib
[ "$driver" = moltenvk ] && driver_dylib=/opt/homebrew/lib/libMoltenVK.dylib
open -n --stderr "$vm/window.log" --env "VK_DRIVER_FILES=$O/share/vulkan/icd.d/$driver.json" \
  --env "VKR_VULKAN_DRIVER=$driver_dylib" --env "DYLD_LIBRARY_PATH=$libraries" \
  --env "SPIKE_LOG_LEVEL=${SPIKE_LOG_LEVEL:-2}" "$app" --args "$vm"
