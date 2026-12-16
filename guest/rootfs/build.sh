#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
context=${BUILD_CONTEXT:-orbstack}
size=${ROOTFS_SIZE:-1G}
mkdir -p "$root/build/guest"
# Without it the Play services stub answers SERVICE_INVALID; git ignores the jar because it is built from the image.
[ -f "$root/guest/android/overlay/system/framework/services.jar" ] || { echo "no patched services.jar: run guest/android/gms/extract-framework.sh, then guest/android/gms/build.sh" >&2; exit 1; }

binfmt=tonistiigi/binfmt@sha256:400a4873b838d1b89194d982c45e5fb3cda4593fbfd7e08a02e76b03b21166f0
if [ ! -f "$root/build/guest/qemu-x86_64" ]; then
  docker --context "$context" create --name "${BUILD_NAME:-tugbuild}-binfmt" "$binfmt" >/dev/null
  docker --context "$context" cp "${BUILD_NAME:-tugbuild}-binfmt":/usr/bin/qemu-x86_64 "$root/build/guest/qemu-x86_64"
  docker --context "$context" rm -v "${BUILD_NAME:-tugbuild}-binfmt" >/dev/null
  docker --context "$context" rmi "$binfmt" >/dev/null
fi

# The smallest x86-64 program, exit(42): boot runs it through FEX to see whether FEX works on this Mac.
x86_exit_42='\177ELF\002\001\001\000\000\000\000\000\000\000\000\000\002\000\076\000\001\000\000\000\170\000\100\000\000\000\000\000\100\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\000\100\000\070\000\001\000\000\000\000\000\000\000\001\000\000\000\005\000\000\000\000\000\000\000\000\000\000\000\000\000\100\000\000\000\000\000\000\000\100\000\000\000\000\000\204\000\000\000\000\000\000\000\204\000\000\000\000\000\000\000\000\020\000\000\000\000\000\000\277\052\000\000\000\270\074\000\000\000\017\005'

docker --context "$context" run --rm --name "${BUILD_NAME:-tugbuild-rootfs}" --sysctl net.ipv6.conf.all.disable_ipv6=1 \
  -v "$here":/in:ro \
  -v "$here/../android":/android:ro \
  -v "$root/build/android/mesa":/android-mesa:ro \
  -v "$root/build/guest":/out \
  -e SIZE="$size" \
  -e X86_EXIT_42="$x86_exit_42" \
  alpine:latest sh -euc '
    apk add -q e2fsprogs
    apk add -q --root /rootfs --initdb --keys-dir /etc/apk/keys --repositories-file /etc/apk/repositories \
      $(grep -v "^#" /in/packages)
    [ -e /rootfs/usr/lib/libgallium-$(cat /out/mesa.version).so ] || { echo "rootfs: rebuild guest/mesa for this Alpine mesa"; exit 1; }
    cp -a /out/mesa/. /rootfs/
    rm /rootfs/usr/lib/libLLVM.so.* /rootfs/usr/lib/libSPIRV-Tools*.so
    chroot /rootfs Xwayland -version >/dev/null 2>&1 || { echo "rootfs: Xwayland does not load"; chroot /rootfs Xwayland -version; exit 1; }
    cp -a /in/files/. /rootfs/
    mkdir -p /rootfs/usr/share/tug/android
    cp -a /android/overlay /android/props /android/remove /rootfs/usr/share/tug/android/
    if [ -d /android-mesa/vendor ]; then
      cp -a /android/gpu /rootfs/usr/share/tug/android/
      cp -a /android-mesa/vendor/. /rootfs/usr/share/tug/android/gpu/vendor/
    fi
    install -m 755 /out/tug-agent /out/tug-runc /out/tug-proxy /out/qemu-x86_64 /rootfs/usr/bin/
    install -m 755 /out/fex /rootfs/usr/bin/fex
    install -m 755 /out/tug-compositor /out/xwayland-xdg-shell /rootfs/usr/bin/
    mkdir -p /rootfs/usr/lib/tug
    cp /out/fex.version /rootfs/usr/lib/tug/
    printf "$X86_EXIT_42" > /rootfs/usr/lib/tug/x86-exit-42
    chmod 755 /rootfs/usr/lib/tug/x86-exit-42
    rm -rf /rootfs/var/cache/apk/* /rootfs/usr/share/man /rootfs/usr/share/doc
    echo tug > /rootfs/etc/hostname
    grep "^VERSION_ID" /rootfs/etc/os-release > /out/rootfs.release
    /rootfs/usr/bin/dockerd --version >> /out/rootfs.release 2>/dev/null || chroot /rootfs dockerd --version >> /out/rootfs.release
    rm -f /out/rootfs.img
    mkfs.ext4 -q -L tugroot -d /rootfs /out/rootfs.img "$SIZE"
  '
echo "rootfs -> build/guest/rootfs.img ($(tr '\n' ' ' < "$root/build/guest/rootfs.release"))"
