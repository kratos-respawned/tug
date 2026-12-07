#!/bin/bash
# A runnable build that differs from build/tug only in the parts given, for A/B runs on one state folder.
# usage: variant.sh <name> [agent=<tug-agent binary>] [tugd=<tugd binary>] [libkrun=<dylib>]
# The agent goes into a copy of build/tug's rootfs.img with debugfs, so nothing else in the guest changes.
set -eu
root=$(cd "$(dirname "$0")/../../../.." && pwd)
name=$1; shift
out=$root/build/variants/$name
rm -rf "$out"; mkdir -p "$out/bin" "$out/lib" "$out/share/tug"
cp -c "$root/build/tug/bin/tug" "$root/build/tug/bin/tugd" "$out/bin/"
cp -c "$root/build/tug/lib/libkrun.dylib" "$out/lib/"
cp -c "$root/build/tug/share/tug/kernel" "$root/build/tug/share/tug/rootfs.img" "$out/share/tug/"
for part in "$@"; do
  file=$(cd "$(dirname "${part#*=}")" && pwd)/$(basename "${part#*=}")
  case $part in
    tugd=*) cp -c "$file" "$out/bin/tugd" ;;
    libkrun=*) cp -c "$file" "$out/lib/libkrun.dylib" ;;
    agent=*)
      docker --context "${BUILD_CONTEXT:-tug-fix}" run --rm -v "$file":/agent:ro -v "$out/share/tug":/out alpine:latest sh -euc '
        apk add -q e2fsprogs-extra
        debugfs -w -R "rm /usr/bin/tug-agent" /out/rootfs.img
        debugfs -w -R "write /agent /usr/bin/tug-agent" /out/rootfs.img
        debugfs -w -R "set_inode_field /usr/bin/tug-agent mode 0100755" /out/rootfs.img
        e2fsck -fn /out/rootfs.img >/dev/null' ;;
  esac
done
echo "$out"
