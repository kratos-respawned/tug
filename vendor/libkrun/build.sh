#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
commit=c4d283c233bc0ae1993c289ec2a1b4da2242f1f8
src="$root/build/libkrun"
out="$root/build/libkrun-out"
[ -d "$src/.git" ] || git clone -q https://github.com/libkrun/libkrun "$src"
cd "$src"
git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch -q origin
git checkout -q -f --detach "$commit"
git reset -q --hard
git clean -qfdx -e target
for patch in "$here"/patches/*.patch; do
  [ -e "$patch" ] && git apply "$patch"
done
cargo build -q --release --manifest-path src/libkrun/Cargo.toml --no-default-features --features blk,net
mkdir -p "$out/lib" "$out/include"
cp include/libkrun.h "$out/include/"
cp target/release/libkrun.dylib "$out/lib/libkrun.dylib"
install_name_tool -id @rpath/libkrun.dylib "$out/lib/libkrun.dylib"
echo "libkrun $(git describe --tags) + $(ls "$here"/patches/*.patch 2>/dev/null | wc -l | tr -d ' ') patches -> $out/lib/libkrun.dylib"
