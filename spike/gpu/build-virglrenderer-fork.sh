#!/bin/sh
# steamac's virglrenderer (steamac host/virglrenderer/build.sh): UTM's fork at 5d26f605 merged with
# upstream main at aafa9bd2, steamac's merge-resolve.py, then its 24 patches. Installs into $S/out-fork,
# leaving the upstream build in $S/out alone. The fork emulates dma-buf, external memory fds and the
# LINEAR DRM modifier for the guest; patch 0013 opens the driver named by VKR_VULKAN_DRIVER.
set -eu
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
R=${RESEARCH:-/Users/kratos/hehe/tug-gpu-research}
recipe=$R/steamac/host/virglrenderer
src=$S/virglrenderer-fork
build=$S/build-virgl-fork
out=$S/out-fork
commit=5d26f605f50f8e22002ec6db5fb775e1992d4e96
upstream=aafa9bd234a43c31004ec768ce000b21cf7b99ca
export MACOSX_DEPLOYMENT_TARGET=15.0

[ -d "$src/.git" ] || { git init -q "$src" && git -C "$src" remote add origin https://github.com/utmapp/virglrenderer.git; }
git -C "$src" cat-file -e "$commit^{commit}" 2> /dev/null || git -C "$src" fetch -q origin "$commit"
git -C "$src" cat-file -e "$upstream^{commit}" 2> /dev/null ||
  git -C "$src" fetch -q https://gitlab.freedesktop.org/virgl/virglrenderer.git "$upstream"
git -C "$src" merge --abort 2> /dev/null || true
git -C "$src" checkout -q -f --detach "$commit"
git -C "$src" clean -q -fdx
export GIT_AUTHOR_NAME=steamac GIT_AUTHOR_EMAIL=steamac@local GIT_COMMITTER_NAME=steamac \
  GIT_COMMITTER_EMAIL=steamac@local GIT_AUTHOR_DATE=2026-10-03T00:00:00Z GIT_COMMITTER_DATE=2026-10-03T00:00:00Z
if ! git -C "$src" merge -q --no-ff --no-edit "$upstream" > /dev/null 2>&1; then
  (cd "$src" && python3 "$recipe/merge-resolve.py")
  git -C "$src" commit -q --no-edit
fi
! git -C "$src" grep -qE '^(<<<<<<<|>>>>>>>) ' -- '*.c' '*.h' '*.build'
for patch in "$recipe"/patches/*.patch; do git -C "$src" apply --whitespace=nowarn "$patch"; done

[ -x "$S/venv-fork/bin/python3" ] || python3 -m venv "$S/venv-fork"
"$S/venv-fork/bin/pip" -q install pyyaml==6.0.3 mako==1.3.10
rm -rf "$build"
PATH=$S/venv-fork/bin:$PATH meson setup "$build" "$src" --prefix="$out" --libdir=lib --buildtype=release \
  -Dvenus=true -Dvulkan-dload=true -Drender-server-mode=thread -Drender-server-worker=thread \
  -Dneptune=false -Dvtest=false -Dtests=false -Dvideo=false -Dcheck-gl-errors=false
ninja -C "$build" install > /dev/null
install_name_tool -id "$out/lib/libvirglrenderer.1.dylib" "$out/lib/libvirglrenderer.1.dylib"
codesign --force --sign - "$out/lib/libvirglrenderer.1.dylib"
ls -l "$out/lib/libvirglrenderer.1.dylib"
