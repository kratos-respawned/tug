#!/bin/sh
# Run before build-virglrenderer.sh. KosmicKrisp from Mesa at the plan's commit (steamac host/kosmickrisp/build.sh lines 610-627),
# with steamac's transform feedback series (0005, 0007 to 0015; 0001 to 0004 and 0006 are upstream at this commit) and
# its LINEAR scanout patches 0016 to 0021, adapted to this commit (kosmickrisp-patches/). Transform feedback lifts
# Zink from OpenGL 2.1 and ES 2.0 to OpenGL 3.3 and ES 3.1.
set -eu
[ -d /Users/kratos/hehe/tug-gpu-spike/mesa/.git ] || git clone -q --filter=blob:none https://gitlab.freedesktop.org/mesa/mesa.git /Users/kratos/hehe/tug-gpu-spike/mesa
git -C /Users/kratos/hehe/tug-gpu-spike/mesa checkout -q -f --detach f8069bb2f043fa6064cd50b2ab6ce8873cde6a7b
for patch in "$(cd "$(dirname "$0")" && pwd)"/kosmickrisp-patches/*.patch; do git -C /Users/kratos/hehe/tug-gpu-spike/mesa apply "$patch"; done
S=/Users/kratos/hehe/tug-gpu-spike
O=$S/out
src=$S/mesa
clc=$S/mesa-clc
llvm=$(brew --prefix llvm)

rm -rf "$S/build-clc" "$clc"
PATH="$S/venv/bin:$PATH:$llvm/bin" meson setup "$S/build-clc" "$src" \
	--prefix="$clc" --buildtype=release -Db_ndebug=true \
	-Dplatforms= -Dvulkan-drivers= -Dgallium-drivers= -Dopengl=false -Dglx=disabled \
	-Degl=disabled -Dgbm=disabled -Dzstd=disabled \
	-Dllvm=enabled -Dshared-llvm=enabled \
	-Dmesa-clc=enabled -Dinstall-mesa-clc=true \
	-Dprecomp-compiler=enabled -Dinstall-precomp-compiler=true
PATH="$S/venv/bin:$PATH:$llvm/bin" ninja -C "$S/build-clc" install > /dev/null

rm -rf "$S/build-kk"
PATH="$clc/bin:$S/venv/bin:$PATH" MACOSX_DEPLOYMENT_TARGET=26.0 meson setup "$S/build-kk" "$src" \
	--buildtype=release -Db_ndebug=true \
	-Dplatforms=macos -Dvulkan-drivers=kosmickrisp -Dgallium-drivers= -Dopengl=false \
	-Dglx=disabled -Degl=disabled -Dgbm=disabled -Dzstd=disabled -Dexpat=disabled \
	-Dllvm=disabled -Dspirv-tools=disabled -Dmesa-clc=system -Dprecomp-compiler=enabled \
	--prefer-static
PATH="$clc/bin:$S/venv/bin:$PATH" MACOSX_DEPLOYMENT_TARGET=26.0 ninja -C "$S/build-kk"

mkdir -p "$O/lib"
cp "$S/build-kk/src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib" "$O/lib/"
install_name_tool -id @rpath/libvulkan_kosmickrisp.dylib "$O/lib/libvulkan_kosmickrisp.dylib"
codesign --force --sign - "$O/lib/libvulkan_kosmickrisp.dylib"
ls -l "$O/lib/libvulkan_kosmickrisp.dylib"
