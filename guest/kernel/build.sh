#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
version=${KERNEL_VERSION:-6.18.66}
context=${BUILD_CONTEXT:-orbstack}
variant=${1:-}
suffix=${variant:+-$variant}
tree=${KERNEL_TREE:-linux-$version}
mkdir -p "$root/build/guest"

docker --context "$context" run --rm --name "${BUILD_NAME:-tugbuild-kernel}" --sysctl net.ipv6.conf.all.disable_ipv6=1 \
  -v tugbuild-cache:/cache \
  -v "$here":/in:ro \
  -v "$root/build/guest":/out \
  -e VERSION="$version" -e VARIANT="$variant" -e SUFFIX="$suffix" -e TREE="$tree" \
  alpine:latest sh -euc '
    apk add -q build-base bc bison flex perl openssl-dev elfutils-dev linux-headers xz diffutils findutils ncurses-dev curl patch
    src=/cache/$TREE
    if [ ! -d "$src" ]; then
      mkdir "$src"
      curl -fsSL https://cdn.kernel.org/pub/linux/kernel/v${VERSION%%.*}.x/linux-$VERSION.tar.xz | tar -xJ --strip-components 1 -C "$src"
    fi
    cd "$src"
    if ! diff -rq /in/patches .tug-patches >/dev/null 2>&1; then
      for patch in $(ls -r .tug-patches/*.patch 2>/dev/null); do patch -R -p1 -s < "$patch"; done
      rm -rf .tug-patches
      for patch in /in/patches/*.patch; do patch -p1 -s < "$patch"; done
      cp -r /in/patches .tug-patches
    fi
    cp /in/base-config .config
    fragments="/in/tug.fragment${VARIANT:+ /in/$VARIANT.fragment}"
    scripts/kconfig/merge_config.sh -m .config $fragments >/dev/null
    make olddefconfig >/dev/null
    for line in $(cat $fragments | grep -E "^(# )?CONFIG_" | sed "s/^# \(CONFIG_[A-Z0-9_]*\) is not set/\1=n/"); do
      key=${line%%=*}; want=${line#*=}
      have=$(grep -E "^$key=" .config | cut -d= -f2- || true)
      [ "$want" = n ] && [ -z "$have" ] && continue
      [ "$have" = "$want" ] || echo "fragment not applied: $line (have ${have:-unset})"
    done
    make -j"$(nproc)" Image >/dev/null
    cp arch/arm64/boot/Image /out/Image$SUFFIX
    cp .config /out/kernel$SUFFIX.config
    make -s kernelrelease > /out/kernel.release
  '
cp "$root/build/guest/kernel$suffix.config" "$here/config-arm64$suffix"
echo "kernel $(cat "$root/build/guest/kernel.release") -> build/guest/Image$suffix"
