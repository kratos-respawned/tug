#!/bin/sh
# Unpacks system.img and vendor.img into $TUG_HOME/android, which tugd shares with the guest as the DAX share
# "android", so Android can map its files from the Mac's file cache. The Mac user owns every file there, so the
# owners and modes Android needs go in the override xattr libkrun reads (user.containers.override_stat); file
# capabilities travel as security.capability, which the share passes through. Needs a tugd started after the
# folder existed. Usage: tree.sh
set -eu
. "$(dirname "$0")/env.sh"
tree=$TUG_HOME/android
mkdir -p "$tree"
rm -rf "$tree/system" "$tree/vendor"
docker run --rm --privileged -v android-images:/images:ro -v "$root/spike/android":/spike:ro tug-waydroid sh -euc '
  mkdir -p /mnt/android /mnt/system /mnt/vendor
  mount -t virtiofs android /mnt/android
  mount -o ro,loop /images/system.img /mnt/system
  mount -o ro,loop /images/vendor.img /mnt/vendor
  for part in system vendor; do
    mkdir /mnt/android/$part
    cp -a /mnt/$part/. /mnt/android/$part/
    python3 /spike/tree-manifest.py /mnt/$part > /mnt/android/$part.manifest
  done
'
python3 -I "$root/spike/android/tree-owners.py" "$tree"
