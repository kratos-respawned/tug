#!/bin/sh
# KosmicKrisp from Mesa at the plan's commit, no patches (steamac host/kosmickrisp/build.sh lines 610-627)
set -eu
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
