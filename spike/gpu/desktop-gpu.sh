#!/bin/sh
# Settings for the Fedora desktop guest, run as root over ssh: sh desktop-gpu.sh <cursor|zink|kopper|ngl|none>
# cursor: mutter draws the cursor into the picture (libkrun drops the cursor plane), and the tug user logs in at boot.
# zink: the settings file of research/linux-gpu.md section 4.5. kopper and ngl add the plan's two fallbacks on top.
set -eu
mkdir -p /etc/environment.d
case "$1" in
cursor)
  echo MUTTER_DEBUG_DISABLE_HW_CURSORS=1 > /etc/environment.d/40-tug-cursor.conf
  sed -i '/^\[daemon\]/a AutomaticLoginEnable=True\nAutomaticLogin=tug' /etc/gdm/custom.conf
  ;;
zink)
  echo MESA_LOADER_DRIVER_OVERRIDE=zink > /etc/environment.d/50-tug-gpu.conf
  printf 'virtio_gpu\nvirtio_input\nvirtio_snd\nvirtiofs\n' > /etc/modules-load.d/tug.conf
  ;;
kopper) echo LIBGL_KOPPER_DRI2=1 >> /etc/environment.d/50-tug-gpu.conf ;;
ngl) echo GSK_RENDERER=ngl >> /etc/environment.d/50-tug-gpu.conf ;;
none) rm -f /etc/environment.d/50-tug-gpu.conf ;;
esac
cat /etc/environment.d/*.conf
