#!/bin/sh
# Copies services.jar out of the system image into build/android/framework, through a container on the dev tugd
# (the Mac has no ext4 reader). Run once per image.
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
export DOCKER_HOST=unix://${TUG_HOME:?set TUG_HOME to the dev tugd}/docker.sock
out=$root/build/android/framework
mkdir -p "$out"
docker run --rm --privileged -v "${IMAGES:-$root/build/android/images}":/images:ro -v "$out":/out alpine \
  sh -c 'mkdir /m && mount -o loop,ro /images/system.img /m && cp /m/system/framework/services.jar /out/'
ls -l "$out/services.jar"
