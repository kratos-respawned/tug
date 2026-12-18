#!/bin/sh
# Settings for the Fedora desktop guest, run as root over ssh: sh desktop-gpu.sh <cursor|zink|kopper|ngl|none>
# cursor: mutter draws the cursor into the picture (libkrun drops the cursor plane), and the tug user logs in at boot.
# zink: Mesa's loader picks zink for every virtio_gpu client through /etc/drirc rather than an environment variable,
# so programs started with a cleaned environment (GNOME Settings' renderer probe) get it too and LIBGL_ALWAYS_SOFTWARE=1
# still means llvmpipe. kopper and ngl add the plan's two fallbacks on top.
set -eu
mkdir -p /etc/environment.d
case "$1" in
cursor)
  echo MUTTER_DEBUG_DISABLE_HW_CURSORS=1 > /etc/environment.d/40-tug-cursor.conf
  sed -i '/^\[daemon\]/a AutomaticLoginEnable=True\nAutomaticLogin=tug' /etc/gdm/custom.conf
  ;;
zink)
  rm -f /etc/environment.d/50-tug-gpu.conf
  cat > /etc/drirc <<'EOF'
<driconf>
  <device driver="loader" kernel_driver="virtio_gpu">
    <application name="all" executable_regexp=".*">
      <option name="dri_driver" value="zink" />
    </application>
  </device>
</driconf>
EOF
  printf 'virtio_gpu\nvirtio_input\nvirtio_snd\nvirtiofs\n' > /etc/modules-load.d/tug.conf
  ;;
kopper) echo LIBGL_KOPPER_DRI2=1 >> /etc/environment.d/50-tug-gpu.conf ;;
ngl) echo GSK_RENDERER=ngl >> /etc/environment.d/50-tug-gpu.conf ;;
none) rm -f /etc/environment.d/50-tug-gpu.conf /etc/drirc ;;
esac
cat /etc/environment.d/*.conf /etc/drirc 2>/dev/null || true
