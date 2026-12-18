#!/bin/sh
# Alpine's mesa, the version the root file system installs, rebuilt without LLVM. The VM's Xwayland only needs
# libGL to load and GLX to list visuals; programs draw with the mesa of their own container or machine.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
context=${BUILD_CONTEXT:-orbstack}
mkdir -p "$root/build/guest"

docker --context "$context" run --rm --name "${BUILD_NAME:-tugbuild-mesa}" --sysctl net.ipv6.conf.all.disable_ipv6=1 \
  -v tugbuild-cache:/cache \
  -v "$root/build/guest":/out \
  alpine:latest sh -euc '
    apk add -q build-base meson python3 py3-mako py3-yaml py3-packaging bison flex xz pkgconf \
      libdrm-dev libx11-dev libxext-dev libxcb-dev libxfixes-dev libxrandr-dev libxshmfence-dev libxxf86vm-dev \
      expat-dev zlib-dev zstd-dev
    version=$(apk search -x mesa | sed "s/^mesa-//; s/-r[0-9]*$//")
    src=/cache/mesa-$version
    [ -f $src/meson.build ] || { mkdir -p $src; wget -qO- https://archive.mesa3d.org/mesa-$version.tar.xz | tar -xJ -C $src --strip-components 1; }
    log=/cache/mesa-build-$version.log
    [ -f /cache/mesa-build-$version/build.ninja ] || meson setup /cache/mesa-build-$version $src \
      --prefix=/usr --buildtype=release -Db_ndebug=true \
      -Dllvm=disabled -Dgallium-drivers=softpipe -Dvulkan-drivers= -Dplatforms=x11 -Dglx=dri -Dgbm=enabled \
      -Degl=disabled -Dgles1=disabled -Dgles2=disabled -Dvideo-codecs= -Dlibunwind=disabled -Dvalgrind=disabled \
      > $log || { tail -30 $log; exit 1; }
    ninja -C /cache/mesa-build-$version >> $log 2>&1 || { tail -30 $log; exit 1; }
    rm -rf /out/mesa
    DESTDIR=/out/mesa meson install -C /cache/mesa-build-$version --no-rebuild --strip >> $log
    rm -rf /out/mesa/usr/include /out/mesa/usr/lib/pkgconfig /out/mesa/usr/share
    echo $version > /out/mesa.version
  '
echo "mesa $(cat "$root/build/guest/mesa.version") without LLVM -> build/guest/mesa/"
