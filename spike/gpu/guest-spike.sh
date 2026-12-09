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
# A script dropped at /Users/cmd.sh runs once in the guest, its output in results/cmd.log.
( while :; do
    if [ -f /Users/cmd.sh ]; then
      mv /Users/cmd.sh /tmp/cmd.sh; sh /tmp/cmd.sh > $out/cmd.log 2>&1; echo "exit $?" >> $out/cmd.log
    fi
    sleep 1
  done ) &
# Free memory goes back to the Mac through the balloon's free page reports, in 128 KiB blocks (order 5 on the
# kernel command line). The page cache only shrinks under pressure, so as in Tug's agent: every 30 s with no disk
# reads, file pages no process maps are reclaimed, and compaction gathers free pages into whole blocks once 64 MB
# more lies scattered than after the last run.
give_back_memory() {
  settled=0
  while :; do
    reads=$(awk '$3 ~ /^vd/ {n += $6} END {print n}' /proc/diskstats)
    if [ "$reads" = "${last_reads:-}" ]; then
      unused=$(awk '/^(Active|Inactive)\(file\):/ {n += $2} /^Mapped:/ {n -= $2} /^Shmem:/ {n += $2} END {printf "%.0f", n * 1024}' /proc/meminfo)
      [ "$unused" -gt $((64 << 20)) ] && echo "$unused" > /sys/fs/cgroup/memory.reclaim 2> /dev/null
      scattered=$(awk '{for (o = 0; o < 5 && 5 + o <= NF; o++) n += $(5 + o) * 4096 * 2 ^ o} END {printf "%.0f", n}' /proc/buddyinfo)
      if [ "$scattered" -gt $((settled + (64 << 20))) ]; then
        echo 1 > /proc/sys/vm/compact_memory
        settled=$(awk '{for (o = 0; o < 5 && 5 + o <= NF; o++) n += $(5 + o) * 4096 * 2 ^ o} END {printf "%.0f", n}' /proc/buddyinfo)
      elif [ "$scattered" -lt "$settled" ]; then
        settled=$scattered
      fi
    fi
    last_reads=$reads
    sleep 30
  done
}
if [ "$mode" = idle ]; then
  give_back_memory &
  echo idle-ready
  exec sleep 100000
fi
dockerd --iptables=false --ip6tables=false --bridge=none > $out/dockerd.log 2>&1 &
i=0; until docker info > /dev/null 2>&1 || [ $i -gt 60 ]; do sleep 1; i=$((i + 1)); done
if [ "$mode" = game ]; then
  # Docker's data is on the data disk, so the image survives reboots; the 1.1 GB tar is read only when it changed.
  [ "$(docker image inspect -f '{{.Id}}' tugspike/fedora-game:44 2>/dev/null)" = "$(cat /Users/fedora-game.id)" ] ||
    docker load -q -i /Users/fedora-game.tar
  echo "image ready at $(cut -d' ' -f1 /proc/uptime) s"
  give_back_memory &
  # game.sh runs one session; it is read again each time, so a new one needs no reboot.
  while :; do sh /Users/game.sh; sleep 2; done
fi
case $mode in cube|input|weston|soft)
  docker load -q -i /Users/fedora-kms.tar
  kms() { docker run --rm --runtime runc --network none --privileged --device /dev/dri -v /dev/input:/dev/input "$@"; }
  # kmscube quits when stdin becomes readable, so it gets a pipe that never writes.
  cube() { sleep 100000 | kms -i $zink tugspike/fedora-kms:44 kmscube "$@"; }
  zink="-e MESA_LOADER_DRIVER_OVERRIDE=zink"
  [ "$mode" = soft ] && zink="-e LIBGL_ALWAYS_SOFTWARE=1"
  ls -l /dev/dri > $out/dri.txt 2>&1
  kms tugspike/fedora-kms:44 modetest -c > $out/modetest.txt 2>&1
  ls -l /dev/input > $out/input.txt 2>&1
  kms -e VK_DRIVER_FILES=/usr/share/vulkan/icd.d/virtio_icd.aarch64.json tugspike/fedora-kms:44 vulkaninfo 2>&1 \
    | grep -E "deviceName|dma_buf|drm_format_modifier|external_memory_fd|physical_device_drm|custom_border" | sort -u > $out/venus-extensions.txt
  for platform in gbm surfaceless; do
    kms $zink tugspike/fedora-kms:44 eglinfo -B -p $platform > $out/eglinfo-$platform.txt 2>&1
  done
  case $mode in
  cube|soft) cube > $out/kmscube-$mode.log 2>&1 ;;
  input)
    cube > $out/kmscube-input.log 2>&1 &
    echo input-ready > $out/input-ready
    for dev in /dev/input/event*; do
      kms -v $out:/results tugspike/fedora-kms:44 sh -c \
        "echo evtest $dev; timeout -s KILL 20 stdbuf -oL evtest $dev > /results/evtest-$(basename $dev).log 2>&1" &
      evtests="${evtests:-} $!"
    done
    wait $evtests ;;
  weston)
    ( while :; do kms tugspike/fedora-kms:44 modetest -c 2>&1 | grep -E "^[0-9]|#[0-3] " | head -5 | sed "s/^/$(cut -d' ' -f1 /proc/uptime) /"; sleep 0.25; done ) > $out/modetest-loop.txt 2>&1 &
    # Weston follows hotplugs through udev: udevd needs the kernel's uevents, which only the guest's
    # own network namespace receives (the guest has no network device).
    docker run --rm --runtime runc --network host --privileged --device /dev/dri -v /dev/input:/dev/input \
      $zink -e LIBSEAT_BACKEND=noop -e XDG_RUNTIME_DIR=/tmp tugspike/fedora-kms:44 sh -c \
      '/usr/lib/systemd/systemd-udevd --daemon; udevadm trigger --action=add; udevadm settle
       weston --backend=drm --socket=wayland-1 --continue-without-input --idle-time=0 > /tmp/w.log 2>&1 & sleep 3
       WAYLAND_DISPLAY=wayland-1 weston-simple-egl -f; cat /tmp/w.log' > $out/weston.log 2>&1 ;;
  esac
  dmesg | grep -iE "virtio.gpu|virtio_gpu|\[drm\]|input" | tail -30
  echo done; sync; poweroff -f ;;
esac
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
