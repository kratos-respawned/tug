#!/bin/sh
set -eu
cd "$(dirname "$0")"
vendor/libkrun/build.sh
swift build -c release --product tugd
swift build -c release --product tug
mkdir -p build/tug/bin build/tug/lib build/tug/share/tug
cp .build/release/tug .build/release/tugd build/tug/bin/
cp build/libkrun-out/lib/libkrun.dylib build/tug/lib/
codesign --force --sign - build/tug/lib/libkrun.dylib
# libkrun needs the hypervisor entitlement and vmnet the virtualization one.
codesign --force --sign - --entitlements tugd.entitlements build/tug/bin/tugd
cp -c build/guest/Image build/tug/share/tug/kernel
cp -c build/guest/rootfs.img build/tug/share/tug/rootfs.img
echo "build/tug/bin/tug, build/tug/bin/tugd"
