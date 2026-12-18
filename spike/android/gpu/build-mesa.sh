#!/bin/sh
# Mesa for Android with Zink and Venus only, from the KosmicKrisp Mesa tree (build-kosmickrisp.sh), with the NDK.
# The vendor image's Mesa 26.0.8 cannot allocate through GBM on Zink, so gralloc has no GPU buffers: on Android, GBM
# asks Zink for a kopper screen, which Android builds leave out, and Venus hides dma-buf fds, which Zink's DRM screen
# needs, and Zink puts shared LINEAR images where Venus cannot make them mappable, so the compositor reads black.
# mesa-zink-gbm.patch fixes all three; android-strict=false lets Venus offer Vulkan 1.4 and maintenance5 for Zink.
# Installs the vendor libraries Waydroid's image names into build/android/mesa/vendor, laid over /vendor with GPU=1.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
build=${BUILD:-$S/build-mesa-android}
ndk=$HOME/Library/Android/sdk/ndk/27.0.12077973/toolchains/llvm/prebuilt/darwin-x86_64
out=$root/build/android/mesa/vendor/lib64
git -C "$S/mesa" apply --reverse --check "$here/mesa-zink-gbm.patch" 2>/dev/null || git -C "$S/mesa" apply "$here/mesa-zink-gbm.patch"
cat > "$S/android-cross.txt" <<CROSS
[binaries]
c = '$ndk/bin/aarch64-linux-android33-clang'
cpp = '$ndk/bin/aarch64-linux-android33-clang++'
ar = '$ndk/bin/llvm-ar'
strip = '$ndk/bin/llvm-strip'
c_ld = 'lld'
cpp_ld = 'lld'
pkg-config = '/usr/bin/false'

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'

[built-in options]
cpp_link_args = ['-static-libstdc++']
CROSS
[ -d "$build" ] || PATH=/opt/homebrew/opt/bison/bin:$S/venv/bin:$PATH meson setup "$build" "$S/mesa" --cross-file "$S/android-cross.txt" \
  --buildtype=release -Db_ndebug=true -Dallow-fallback-for=libdrm -Dgbm-backends-path=/vendor/lib64 \
  -Dplatforms=android -Dandroid-stub=true -Dandroid-strict=false -Dplatform-sdk-version=33 -Dandroid-libbacktrace=disabled \
  -Dgallium-drivers=zink -Dvulkan-drivers=virtio -Dgbm=enabled -Degl=enabled -Dgles1=enabled -Dgles2=enabled \
  -Dopengl=true -Dglx=disabled -Degl-lib-suffix=_mesa -Dgles-lib-suffix=_mesa -Dllvm=disabled -Dzstd=disabled \
  -Dexpat=disabled -Dxmlconfig=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dspirv-tools=disabled \
  -Dmesa-clc=auto -Dprecomp-compiler=auto -Dvideo-codecs=
PATH=/opt/homebrew/opt/bison/bin:$S/venv/bin:$PATH ninja -C "$build" > /dev/null
rm -rf "$out" && mkdir -p "$out/egl" "$out/hw"
cp "$build/src/gallium/targets/dri/libgallium_dri.so" "$build/src/gbm/backends/dri/dri_gbm.so" \
  "$build/src/gbm/libgbm_mesa.so" "$build/subprojects/libdrm-2.4.133/libdrm.so" "$out/"
cp "$build/src/egl/libEGL_mesa.so" "$build/src/mesa/glapi/es2api/libGLESv2_mesa.so" \
  "$build/src/mesa/glapi/es1api/libGLESv1_CM_mesa.so" "$out/egl/"
cp "$build/src/virtio/vulkan/libvulkan_virtio.so" "$out/hw/vulkan.virtio.so"
"$ndk/bin/llvm-strip" "$out"/*.so "$out"/egl/*.so "$out"/hw/*.so
du -sh "$out"
