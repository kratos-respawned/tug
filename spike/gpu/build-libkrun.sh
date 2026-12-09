#!/bin/sh
# libkrun at Tug's pin with Tug's patches, then the steamac GPU patches listed in steamac-patches.txt and the
# spike's own 0*.patch here, which only upstream virglrenderer needs. OUT picks the virglrenderer to link: $S/out
# (upstream) or $S/out-fork (build-virglrenderer-fork.sh); libkrun is installed into the same folder.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tug=$(cd "$here/../.." && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
R=${RESEARCH:-/Users/kratos/hehe/tug-gpu-research}
O=${OUT:-$S/out}
commit=c4d283c233bc0ae1993c289ec2a1b4da2242f1f8
src=$S/libkrun
[ -d "$src/.git" ] || git clone -q "$R/libkrun" "$src"
cd "$src"
git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch -q https://github.com/libkrun/libkrun
git checkout -q -f --detach "$commit"
git reset -q --hard
git clean -qfdx -e target
for patch in "$tug"/vendor/libkrun/patches/*.patch; do git apply "$patch"; done
grep -v '^#' "$here/steamac-patches.txt" | while read -r name; do
  [ -n "$name" ] && git apply "$R/steamac/host/libkrun/patches/$name"
done
git apply "$here/sound-qos-helper.patch"
if [ "$O" = "$S/out" ]; then for patch in "$here"/0*.patch; do git apply "$patch"; done; fi
PATH=/opt/homebrew/opt/rustup/bin:$PATH PKG_CONFIG_PATH=$O/lib/pkgconfig LIBRARY_PATH=$O/lib \
  cargo build -q --release --manifest-path src/libkrun/Cargo.toml --no-default-features --features blk,net,gpu,input,snd
mkdir -p "$O/lib" "$O/include"
cp include/libkrun.h "$O/include/"
# Installed by rename, so a running VM keeps its mapped copy.
cp target/release/libkrun.dylib "$O/lib/libkrun.dylib.new"
install_name_tool -id @rpath/libkrun.dylib "$O/lib/libkrun.dylib.new"
codesign --force --sign - "$O/lib/libkrun.dylib.new"
mv -f "$O/lib/libkrun.dylib.new" "$O/lib/libkrun.dylib"
echo "libkrun $(git describe --tags) -> $O/lib/libkrun.dylib"
