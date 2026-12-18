#!/bin/sh
# Builds the empty home, the launcher apps helper and the framework config overlay into overlay/, with the SDK's own tools.
set -eu
cd "$(dirname "$0")"
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
tools=$sdk/build-tools/36.0.0
android_jar=$sdk/platforms/android-33/android.jar
keystore=$HOME/.android/debug.keystore
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

sign() { "$tools/apksigner" sign --ks "$keystore" --ks-pass pass:android --key-pass pass:android --v4-signing-enabled false --out "$2" "$1"; }

"$tools/aapt2" link -o "$out/home.apk" -I "$android_jar" --manifest home/AndroidManifest.xml
javac -source 11 -target 11 -classpath "$android_jar" -d "$out/classes" home/src/dev/tug/home/Home.java
"$tools/d8" --min-api 33 --lib "$android_jar" --output "$out" $(find "$out/classes" -name '*.class')
(cd "$out" && zip -q home.apk classes.dex)
mkdir -p overlay/system/system_ext/priv-app/TugHome
sign "$out/home.apk" overlay/system/system_ext/priv-app/TugHome/TugHome.apk

# The launcher apps helper: a dex jar app_process runs, no APK.
javac -source 11 -target 11 -classpath "$android_jar" -d "$out/apps" apps/src/dev/tug/apps/Apps.java
mkdir -p "$out/apps-dex"
"$tools/d8" --min-api 33 --lib "$android_jar" --output "$out/apps-dex" $(find "$out/apps" -name '*.class')
mkdir -p overlay/system/framework
(cd "$out/apps-dex" && rm -f "$OLDPWD/overlay/system/framework/tug-apps.jar" && zip -q "$OLDPWD/overlay/system/framework/tug-apps.jar" classes.dex)

"$tools/aapt2" compile --dir config/res -o "$out/config.zip"
"$tools/aapt2" link -o "$out/config.apk" -I "$android_jar" --manifest config/AndroidManifest.xml "$out/config.zip"
mkdir -p overlay/vendor/overlay
sign "$out/config.apk" overlay/vendor/overlay/TugConfig.apk
