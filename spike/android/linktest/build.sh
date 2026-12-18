#!/bin/sh
# Builds linktest.apk, signed with the debug key, into build/android/.
set -eu
cd "$(dirname "$0")"
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
tools=$sdk/build-tools/36.0.0
out=../../../build/android
"$tools/aapt2" link -o "$out/linktest-unsigned.apk" -I "$sdk/platforms/android-33/android.jar" --manifest AndroidManifest.xml
"$tools/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --key-pass pass:android --out "$out/linktest.apk" "$out/linktest-unsigned.apk" 2>/dev/null
rm "$out/linktest-unsigned.apk"
