#!/bin/sh
# libkrun at Tug's pin with Tug's patches, then the steamac GPU patches listed in steamac-patches.txt.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tug=$(cd "$here/../.." && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
R=${RESEARCH:-/Users/kratos/hehe/tug-gpu-research}
O=$S/out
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
for patch in "$here"/0*.patch; do if [ -f "$patch" ]; then git apply "$patch"; fi; done
PATH=/opt/homebrew/opt/rustup/bin:$PATH PKG_CONFIG_PATH=$O/lib/pkgconfig LIBRARY_PATH=$O/lib \
  cargo build -q --release --manifest-path src/libkrun/Cargo.toml --no-default-features --features blk,net,gpu,input
mkdir -p "$O/lib" "$O/include"
cp include/libkrun.h "$O/include/"
cp target/release/libkrun.dylib "$O/lib/libkrun.dylib"
install_name_tool -id @rpath/libkrun.dylib "$O/lib/libkrun.dylib"
codesign --force --sign - "$O/lib/libkrun.dylib"
echo "libkrun $(git describe --tags) -> $O/lib/libkrun.dylib"
