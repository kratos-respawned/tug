#!/bin/sh
# Runs once in the guest after /etc/tug/boot. /Users is the launcher's share folder.
export PATH=/Users/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
out=/Users/results
mode=$(cat /Users/mode 2>/dev/null || echo bench)
log=$out/guest-$mode.log
exec > "$log" 2>&1
echo "kernel $(uname -r)"
ls -l /dev/dri 2>&1
dmesg | grep -iE "virtio.gpu|virtio_gpu|\[drm\]" | head -20
if [ "$mode" = idle ]; then
  echo idle-ready
  exec sleep 100000
fi
dockerd --iptables=false --ip6tables=false --bridge=none > $out/dockerd.log 2>&1 &
i=0; until docker info > /dev/null 2>&1 || [ $i -gt 60 ]; do sleep 1; i=$((i + 1)); done
docker image inspect tugspike/fedora-vk:44 > /dev/null 2>&1 || docker load -q -i /Users/fedora-vk.tar
run() { driver=$1; shift; docker run --rm --runtime runc --network none --device /dev/dri/renderD128 -e VK_DRIVER_FILES=$driver tugspike/fedora-vk:44 "$@"; }
lavapipe=/usr/share/vulkan/icd.d/lvp_icd.aarch64.json
venus=/usr/share/vulkan/icd.d/virtio_icd.aarch64.json
echo "== icd files"; run "" ls /usr/share/vulkan/icd.d
echo "== zink"; run "" sh -c 'ls /usr/lib64/dri/ | grep -i -E "zink|libgallium"; strings /usr/lib64/libgallium-*.so 2>/dev/null | grep -c zink_'
echo "== vulkaninfo venus"; run $venus vulkaninfo --summary
echo "== vkmark venus"; timeout 600 docker run --rm --runtime runc --network none --device /dev/dri/renderD128 -e VK_DRIVER_FILES=$venus tugspike/fedora-vk:44 vkmark --winsys headless; echo "vkmark exit $?"
[ "$mode" = venus ] || { echo "== vulkaninfo lavapipe"; run $lavapipe vulkaninfo --summary; }
[ "$mode" = venus ] || { echo "== vkmark lavapipe"; timeout 900 docker run --rm --runtime runc --network none -e VK_DRIVER_FILES=$lavapipe tugspike/fedora-vk:44 vkmark --winsys headless; echo "vkmark exit $?"; }
echo "== vkmark venus 2880x1800"; timeout 600 docker run --rm --runtime runc --network none --device /dev/dri/renderD128 -e VK_DRIVER_FILES=$venus tugspike/fedora-vk:44 vkmark --winsys headless -s 2880x1800; echo "vkmark exit $?"
[ "$mode" = venus ] || { echo "== vkmark lavapipe 2880x1800"; timeout 900 docker run --rm --runtime runc --network none -e VK_DRIVER_FILES=$lavapipe tugspike/fedora-vk:44 vkmark --winsys headless -s 2880x1800; echo "vkmark exit $?"; }
dmesg | grep -iE "virtio.gpu|virtio_gpu|\[drm\]|blob|fault|error" | tail -20
echo done
sync
poweroff -f
