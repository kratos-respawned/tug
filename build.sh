#!/bin/sh
set -eu
cd "$(dirname "$0")"
[ -e build/guest/Image ] || { echo "no guest kernel yet: run guest/build.sh first" >&2; exit 1; }
vendor/libkrun/build.sh
swift build -c release --product tugd
swift build -c release --product tug
swift build -c release --product tugvm
swift build -c release --product tugapp
guest/vmtools/build.sh
mkdir -p build/tug/bin build/tug/lib build/tug/share/tug
# A running tugd keeps its files; writing over them in place would kill it.
rm -f build/tug/bin/tug build/tug/bin/tugd build/tug/lib/libkrun.dylib build/tug/share/tug/kernel build/tug/share/tug/rootfs.img
cp .build/release/tug .build/release/tugd build/tug/bin/
cp build/libkrun-out/lib/libkrun.dylib build/tug/lib/
codesign --force --sign - build/tug/lib/libkrun.dylib
# libkrun needs the hypervisor entitlement and vmnet the virtualization one; naming tugd keeps macOS's /Users answer across builds.
codesign --force --sign - --entitlements tugd.entitlements -i dev.tug.daemon -r='designated => identifier "dev.tug.daemon"' build/tug/bin/tugd
cp -c build/guest/Image build/tug/share/tug/kernel
cp -c build/guest/rootfs.img build/tug/share/tug/rootfs.img
vm_app="build/tug/Tug VM.app"
rm -rf "$vm_app" build/tugvm.iconset
mkdir -p "$vm_app/Contents/MacOS" "$vm_app/Contents/Resources" build/tugvm.iconset
cp .build/release/tugvm "$vm_app/Contents/MacOS/"
for size in 16 32 128 256 512; do
  sips -z $size $size docs/icon.png --out build/tugvm.iconset/icon_${size}x${size}.png >/dev/null
  sips -z $((size * 2)) $((size * 2)) docs/icon.png --out build/tugvm.iconset/icon_${size}x${size}@2x.png >/dev/null
done
iconutil -c icns build/tugvm.iconset -o "$vm_app/Contents/Resources/Tug VM.icns"
mkdir "$vm_app/Contents/Resources/guest-tools"
cp build/guest/tug-guest guest/vmtools/install.sh guest/vmtools/tug-guest.service "$vm_app/Contents/Resources/guest-tools/"
cat > "$vm_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>tugvm</string>
    <key>CFBundleIdentifier</key><string>dev.tug.vm</string>
    <key>CFBundleName</key><string>Tug VM</string>
    <key>CFBundleIconFile</key><string>Tug VM</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# An ad hoc signature names the exact build; naming the bundle instead keeps macOS's folder answers across builds.
codesign --force --sign - --entitlements tugd.entitlements -r='designated => identifier "dev.tug.vm"' "$vm_app"
linux_app="build/tug/Tug Linux App.app"
rm -rf "$linux_app"
mkdir -p "$linux_app/Contents/MacOS" "$linux_app/Contents/Resources"
cp .build/release/tugapp "$linux_app/Contents/MacOS/"
cp "$vm_app/Contents/Resources/Tug VM.icns" "$linux_app/Contents/Resources/Tug Linux App.icns"
cat > "$linux_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>tugapp</string>
    <key>CFBundleIdentifier</key><string>dev.tug.linux-app</string>
    <key>CFBundleName</key><string>Tug Linux App</string>
    <key>CFBundleIconFile</key><string>Tug Linux App</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - -r='designated => identifier "dev.tug.linux-app"' "$linux_app"
echo "build/tug/bin/tug, build/tug/bin/tugd, build/tug/Tug VM.app, build/tug/Tug Linux App.app"
