#!/bin/sh
# Builds the test app with Gradle 8.13 (downloads AGP's and Firebase's libraries on first use) into build/.
set -eu
cd "$(dirname "$0")"
# Gradle 8.13 runs on Java 21 at most; Android Studio's own JDK is newer.
export JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home -v 21)}
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
gradle=${GRADLE:-$(ls -d "$HOME"/.gradle/wrapper/dists/gradle-8.13-bin/*/gradle-8.13/bin/gradle | head -1)}
"$gradle" --quiet assembleDebug
ls -l build/outputs/apk/debug/gmstest-debug.apk

# The app that must not be allowed to spoof, built like the stubs.
tools=$ANDROID_HOME/build-tools/36.0.0
out=build/outputs/apk/debug
sed "s/@GOOGLE_CERTIFICATE@/$(cat ../google-certificate.hex)/" spooftest/AndroidManifest.xml > build/spooftest.xml
"$tools/aapt2" link -o build/spooftest-unsigned.apk -I "$ANDROID_HOME/platforms/android-33/android.jar" --manifest build/spooftest.xml
"$tools/apksigner" sign --ks "$HOME/.android/debug.keystore" --ks-pass pass:android --key-pass pass:android --out "$out/spooftest.apk" build/spooftest-unsigned.apk 2>/dev/null
ls -l "$out/spooftest.apk"
