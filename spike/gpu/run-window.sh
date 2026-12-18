#!/bin/sh
# Prepares the VM folder, builds the window app and opens it.
# Usage: run-window.sh [cube|soft|input|weston|game|idle|desktop] [kosmickrisp|moltenvk] [fork|upstream]
# desktop boots Fedora 44 Workstation from its own disk ($S/fedora-desktop/disk.raw) through EFI firmware, with a network;
# DESKTOP_KERNEL=1 boots that disk's root with the spike's GPU kernel instead.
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
desktop=$S/fedora-desktop
if [ "$mode" = desktop ]; then
  vm=$desktop
  mkdir -p "$vm/share"
  cp "$here/desktop-setup.sh" "$vm/share/"
else
  . "$here/prepare-vm.sh"
fi
[ "$mode" = desktop ] || [ -f "$vm/share/fedora-kms.tar" ] || { docker --context tug build -q -t tugspike/fedora-kms:44 "$here/fedora-kms" && docker --context tug save tugspike/fedora-kms:44 -o "$vm/share/fedora-kms.tar"; }
if [ "$mode" = game ]; then
  # Without provenance the image id stays the same while nothing changed, so the tar is saved again, and the guest
  # loads it again, only after a real change (BuildKit's provenance carries a build time).
  docker --context tug build --provenance=false -q -t tugspike/fedora-game:44 "$here/fedora-game" > /dev/null
  image=$(docker --context tug image inspect -f '{{.Id}}' tugspike/fedora-game:44)
  [ "$(cat "$vm/share/fedora-game.id" 2>/dev/null)" = "$image" ] ||
    { docker --context tug save tugspike/fedora-game:44 -o "$vm/share/fedora-game.tar" && echo "$image" > "$vm/share/fedora-game.id"; }
  cp "$here/game.sh" "$vm/share/game.sh"
fi
link=$O/lib
[ "$renderer" = fork ] && link=$S/out-fork/lib
swift build -c release --package-path "$here/window" -Xcc -I"$S/libkrun/include" \
  -Xlinker -L"$link" -Xlinker -rpath -Xlinker "$link"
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
# gamescope reads only relative pointer motion.
pointer=absolute
[ "$mode" = game ] && pointer=relative
set --
if [ "$mode" = desktop ]; then
  set -- --env "SPIKE_DISK=$desktop/disk.raw" --env "SPIKE_NETWORK=${SPIKE_NETWORK:-192.168.245.0}"
  if [ -n "${DESKTOP_KERNEL:-}" ]; then
    cp "$here/../../build/guest/Image-gpu" "$vm/kernel"
    set -- "$@" --env "SPIKE_CMDLINE=console=hvc0 root=/dev/vda3 rootflags=subvol=root rw rhgb page_reporting.page_reporting_order=5"
  else
    set -- "$@" --env "SPIKE_FIRMWARE=${SPIKE_FIRMWARE:-/opt/homebrew/share/krunkit/KRUN_EFI.silent.fd}"
  fi
fi
memory=${SPIKE_MEMORY_MIB:-2048}
[ "$mode" = desktop ] && memory=${SPIKE_MEMORY_MIB:-6144}
open -n --stderr "$vm/window.log" "$@" --env "VK_DRIVER_FILES=$O/share/vulkan/icd.d/$driver.json" \
  --env "VKR_VULKAN_DRIVER=$driver_dylib" --env "DYLD_LIBRARY_PATH=$libraries" \
  --env "SPIKE_LOG_LEVEL=${SPIKE_LOG_LEVEL:-2}" --env "SPIKE_MEMORY_MIB=$memory" --env "SPIKE_POINTER=$pointer" --env "SPIKE_CURSOR=${SPIKE_CURSOR:-follow}" \
  "$app" --args "$vm"
