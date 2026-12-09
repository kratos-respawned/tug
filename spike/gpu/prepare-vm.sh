#!/bin/sh
# Prepares the VM folder: guest kernel, a fresh copy of Tug's root with the spike script, data disk, docker CLI and images.
# Sourced by run.sh and run-window.sh with here, S, O, vm and rootfs set.
mkdir -p "$vm/share/results" "$vm/share/bin"
# Tug's root file system has dockerd but no docker command.
[ -x "$vm/share/bin/docker" ] || docker --context tug run --rm -v "$vm/share/bin":/out docker:cli cp /usr/local/bin/docker /out/docker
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
