#!/bin/sh
# Prepares a VM folder and runs the launcher. Usage: run.sh <bench|idle> [kosmickrisp|moltenvk] [--no-gpu]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
O=$S/out
vm=$S/vm
mode=${1:-bench}
driver=${2:-kosmickrisp}
rootfs=${ROOTFS:-/Users/kratos/hehe/tug-integration/build/guest/rootfs.img}
. "$here/prepare-vm.sh"
[ -f "$vm/share/fedora-vk.tar" ] || { docker --context tug build -q -t tugspike/fedora-vk:44 "$here/fedora-vk" && docker --context tug save tugspike/fedora-vk:44 -o "$vm/share/fedora-vk.tar"; }
cc -O2 -Wall -I"$O/include" -L"$O/lib" -lkrun -Wl,-rpath,"$O/lib" -o "$S/launcher" "$here/launcher.c"
codesign --force --sign - --entitlements "$here/../../tugd.entitlements" "$S/launcher"
echo "$mode" > "$vm/share/mode"
rm -f "$vm/console.log"
VK_DRIVER_FILES=$O/share/vulkan/icd.d/$driver.json DYLD_LIBRARY_PATH=$O/lib exec "$S/launcher" "$vm" ${3:-}
