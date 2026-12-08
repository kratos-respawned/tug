#!/bin/sh
set -e
cd "$(dirname "$0")"
swift build -c release --product Tug
app=build/Tug.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp "$(swift build -c release --show-bin-path)/Tug" "$app/Contents/MacOS/Tug"
rm -rf "$app/Contents/Resources/Fonts" && cp -R Resources/Fonts "$app/Contents/Resources/"
if [ ! -f build/Tug.icns ] || [ ../docs/icon.svg -nt build/Tug.icns ]; then
  swift scripts/make-icon.swift ../docs/icon.svg build/Tug.icns
fi
cp build/Tug.icns "$app/Contents/Resources/Tug.icns"
if [ ! -f build/Assets.car ] || [ -n "$(find Resources/Assets.xcassets -newer build/Assets.car)" ]; then
  xcrun actool Resources/Assets.xcassets --compile build --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist build/assets.plist >/dev/null
fi
cp build/Assets.car "$app/Contents/Resources/"
# Naming the bundle, not this build, keeps macOS's folder answers across builds.
codesign -s - --force -r='designated => identifier "dev.tug.app"' "$app" 2>/dev/null
[ "$1" = "build" ] && exit 0
pkill -x Tug || true
open "$app"
