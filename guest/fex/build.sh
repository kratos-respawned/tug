#!/bin/sh
# FEX, the x86-64 translator the guest registers for x86 programs, as one static binary that also runs
# inside x86 containers, where none of the guest's arm64 libraries are visible. It is linked at a fixed
# address above the 47-bit x86 address space; as static-pie it crashed and hung.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
context=${BUILD_CONTEXT:-orbstack}
tag=FEX-2612
commit=76adaa0f69d5534cd4d6978983d3a165ae39242c
src="$root/build/fex-src"
mkdir -p "$root/build/guest"

if [ "$(git -C "$src" rev-parse HEAD 2>/dev/null)" != "$commit" ]; then
  rm -rf "$src"
  git clone -q --depth 1 --branch "$tag" https://github.com/FEX-Emu/FEX.git "$src"
  for module in External/fmt External/jemalloc_glibc External/range-v3 External/rpmalloc External/unordered_dense \
    External/vixl External/xxhash External/drm-headers External/Vulkan-Headers External/tracy Source/Common/cpp-optparse; do
    git -C "$src" submodule update -q --init --depth 1 "$module"
  done
fi
git -C "$src" checkout -q -- .
git -C "$src" submodule foreach -q git checkout -q -- .
for patch in "$here"/patches/*.patch; do patch -s -p1 -d "$src" < "$patch"; done

docker --context "$context" run --rm --name "${BUILD_NAME:-tugbuild-fex}" -e BUILD_NAME="${BUILD_NAME:-}" \
  -v "$src":/src:ro \
  -v tugbuild-cache:/cache \
  -v "$root/build/guest":/out \
  ubuntu:24.04 sh -euc '
    apt-get -qq update >/dev/null
    DEBIAN_FRONTEND=noninteractive apt-get -qq install -y --no-install-recommends \
      clang lld llvm cmake ninja-build python3 python3-packaging git ca-certificates libc6-dev >/dev/null
    build=/cache/fex-build${BUILD_NAME:+-$BUILD_NAME}
    mkdir -p $build
    rm -f $build/CMakeCache.txt
    cmake -S /src -B $build -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
      -DCMAKE_EXE_LINKER_FLAGS="-static -no-pie -fuse-ld=lld -Wl,--image-base=0xf00000000000" -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
      -DCMAKE_CXX_SCAN_FOR_MODULES=OFF -DBUILD_TESTING=OFF -DBUILD_FEXCONFIG=OFF -DBUILD_THUNKS=OFF -DENABLE_CCACHE=OFF \
      -DENABLE_OFFLINE_TELEMETRY=OFF >/dev/null
    ninja -C $build FEX > $build/ninja.log || { grep -A20 FAILED $build/ninja.log | head -60; exit 1; }
    install -m 755 $build/Bin/FEX /out/fex
  '
echo "$tag" > "$root/build/guest/fex.version"
echo "fex $tag -> build/guest/fex ($(file -b "$root/build/guest/fex" | cut -d, -f1-2))"
