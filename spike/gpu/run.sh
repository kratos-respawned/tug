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
mkdir -p "$vm/share/results" "$vm/share/bin"
# Tug's root file system has dockerd but no docker command.
[ -x "$vm/share/bin/docker" ] || docker --context tug run --rm -v "$vm/share/bin":/out docker:cli cp /usr/local/bin/docker /out/docker
[ -f "$vm/share/fedora-vk.tar" ] || { docker --context tug build -q -t tugspike/fedora-vk:44 "$here/fedora-vk" && docker --context tug save tugspike/fedora-vk:44 -o "$vm/share/fedora-vk.tar"; }
cc -O2 -Wall -I"$O/include" -L"$O/lib" -lkrun -Wl,-rpath,"$O/lib" -o "$S/launcher" "$here/launcher.c"
codesign --force --sign - --entitlements "$here/../../tugd.entitlements" "$S/launcher"
cp "$here/../../build/guest/Image-gpu" "$vm/kernel"
rm -f "$vm/rootfs.img"
cp -c "$rootfs" "$vm/rootfs.img"
cp "$here/guest-spike.sh" "$vm/spike"
printf '::sysinit:/etc/tug/boot\n::once:/etc/tug/spike\n' > "$vm/inittab"
docker --context tug run --rm -v "$vm":/vm alpine sh -euc '
  apk add -q e2fsprogs-extra
  debugfs -w /vm/rootfs.img -f - > /dev/null <<CMDS
rm /etc/tug/spike
write /vm/spike /etc/tug/spike
sif /etc/tug/spike mode 0100755
rm /etc/inittab
write /vm/inittab /etc/inittab
CMDS'
[ -f "$vm/data.img" ] || mkfile -n 16g "$vm/data.img"
echo "$mode" > "$vm/share/mode"
rm -f "$vm/console.log"
VK_DRIVER_FILES=$O/share/vulkan/icd.d/$driver.json DYLD_LIBRARY_PATH=$O/lib exec "$S/launcher" "$vm" ${3:-}
