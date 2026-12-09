#!/bin/sh
# Upstream virglrenderer with Venus, then the Venus check on every host driver.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
S=${SPIKE:-/Users/kratos/hehe/tug-gpu-spike}
R=${RESEARCH:-/Users/kratos/hehe/tug-gpu-research}
O=$S/out
[ -x "$S/venv/bin/python3" ] || { python3 -m venv "$S/venv" && "$S/venv/bin/pip" -q install mako pyyaml packaging; }
[ -d "$S/virglrenderer/.git" ] || git clone -q https://gitlab.freedesktop.org/virgl/virglrenderer.git "$S/virglrenderer"
git -C "$S/virglrenderer" checkout -q 7b0f9d6ad3a8aca067f086fd9999a37a167d3a6e
# Upstream's tests need EGL, which macOS does not have.
PATH=$S/venv/bin:$PATH meson setup --wipe "$S/build-virgl" "$S/virglrenderer" --prefix="$O" --libdir=lib \
  --buildtype=release -Dvenus=true -Dvulkan-dload=true \
  -Drender-server-mode=thread -Drender-server-worker=thread -Dvideo=false -Dtests=false
ninja -C "$S/build-virgl" install
# venus_check without its first case, which tests a steamac virglrenderer patch.
python3 - "$R/steamac/host/virglrenderer/test/venus_check.c" "$S/venus_check.c" <<'PY'
import sys
s = open(sys.argv[1]).read()
a, b = s.index("    // A flags override"), s.index("    int flags =")
open(sys.argv[2], "w").write(s[:a] + "    setvbuf(stdout, NULL, _IONBF, 0);\n" + s[b:])
PY
cc -std=c11 -Wall -Werror -o "$S/venus_check" "$S/venus_check.c" -I"$O/include" -L"$O/lib" -lvirglrenderer -Wl,-rpath,"$O/lib"
cc -I/opt/homebrew/include -o "$S/host_device" "$here/host_device.c"
mkdir -p "$O/share/vulkan/icd.d"
printf '{"file_format_version":"1.0.1","ICD":{"library_path":"%s/lib/libvulkan_kosmickrisp.dylib","api_version":"1.4.368","is_portability_driver":false}}\n' "$O" > "$O/share/vulkan/icd.d/kosmickrisp.json"
printf '{"file_format_version":"1.0.1","ICD":{"library_path":"/opt/homebrew/lib/libMoltenVK.dylib","api_version":"1.4.0","is_portability_driver":true}}\n' > "$O/share/vulkan/icd.d/moltenvk.json"
# virglrenderer dlopens libvulkan.dylib; the loader then picks the driver from VK_DRIVER_FILES.
ln -sf /opt/homebrew/lib/libvulkan.1.dylib "$O/lib/libvulkan.dylib"
for driver in kosmickrisp moltenvk; do
  echo "== $driver"
  [ "$driver" = moltenvk ] && "$S/host_device" /opt/homebrew/lib/libMoltenVK.dylib || "$S/host_device" "$O/lib/libvulkan_kosmickrisp.dylib"
  VK_DRIVER_FILES=$O/share/vulkan/icd.d/$driver.json DYLD_LIBRARY_PATH=$O/lib "$S/venus_check"
done
