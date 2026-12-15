#!/bin/sh
# Runs as root in the tug-waydroid container before the session starts: mounts the DAX share "android" that
# tree.sh filled, and makes Waydroid bind its system and vendor trees where it would loop mount the images.
set -eu
mkdir -p /mnt/android
mountpoint -q /mnt/android || mount -t virtiofs -o dax=always,ro android /mnt/android
sed -i \
  -e 's|images_dir + "/system.img",|"/mnt/android/system",|' \
  -e 's|tools.config.defaults\["rootfs"\], umount=True)|tools.config.defaults["rootfs"], umount=True, options=["bind"])|' \
  -e 's|images_dir + "/vendor.img",|"/mnt/android/vendor",|' \
  -e 's|^\( *\)tools.config.defaults\["rootfs"\] + "/vendor")|\1tools.config.defaults["rootfs"] + "/vendor", options=["bind"])|' \
  /usr/lib/waydroid/tools/helpers/images.py
grep -c '/mnt/android' /usr/lib/waydroid/tools/helpers/images.py
