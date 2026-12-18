#!/bin/sh
# Builds Play services for Android on Tug into ../overlay: services.jar from the image with restricted signature
# spoofing, a full-display default freeform size and clicks that follow a raised app patched in (spoof/patch), and the
# stub of com.google.android.gms. Needs the image's services.jar (extract-framework.sh).
set -eu
cd "$(dirname "$0")"
here=$(pwd)
root=$(cd ../../.. && pwd)
sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
tools=$sdk/build-tools/36.0.0
android_jar=$sdk/platforms/android-33/android.jar
export JAVA_HOME=${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}
java=$JAVA_HOME/bin
framework=$root/build/android/framework
dexpatcher=$root/build/android/dexpatcher/dexpatcher-1.8.0-beta1.jar
dexpatcher_sha256=c17a312d9d3a4b6cd88f06875b96dd1160cbdeda9f1f94eac79aae07353c39e8
overlay=$here/../overlay
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

[ -f "$framework/services.jar" ] || { echo "no $framework/services.jar: run extract-framework.sh" >&2; exit 1; }
if [ ! -f "$dexpatcher" ]; then
  mkdir -p "$(dirname "$dexpatcher")"
  curl -fsSL -o "$dexpatcher" https://github.com/DexPatcher/dexpatcher-tool/releases/download/v1.8.0-beta1/dexpatcher-1.8.0-beta1.jar
fi
[ "$(shasum -a 256 "$dexpatcher" | cut -d' ' -f1)" = "$dexpatcher_sha256" ] || { echo "$dexpatcher: unexpected sha256" >&2; exit 1; }

# services.jar: wrap ComputerEngine.generatePackageInfo, then repack the jar's dex files stored and aligned like the original.
(cd "$out" && unzip -q -o "$dexpatcher" dexpatcher-annotation-1.8.0-beta1.jar)
mkdir -p "$out/stubs" "$out/patch" "$out/patched"
"$java/javac" -source 11 -target 11 -nowarn -d "$out/stubs" -classpath "$android_jar" $(find spoof/stubs -name '*.java')
"$java/javac" -source 11 -target 11 -nowarn -d "$out/patch" \
  -classpath "$out/stubs:$android_jar:$out/dexpatcher-annotation-1.8.0-beta1.jar" $(find spoof/patch -name '*.java')
"$tools/d8" --min-api 33 --lib "$android_jar" --classpath "$out/stubs" --classpath "$out/dexpatcher-annotation-1.8.0-beta1.jar" \
  --output "$out" $(find "$out/patch" -name '*.class')
"$java/java" -jar "$dexpatcher" --multi-dex --api-level 33 --output "$out/patched" "$framework/services.jar" "$out/classes.dex"
cp "$framework/services.jar" "$out/services.jar"
zip -q -d "$out/services.jar" 'classes*.dex'
(cd "$out/patched" && zip -q -0 "$out/services.jar" classes*.dex)
mkdir -p "$overlay/system/framework"
rm -f "$overlay/system/framework/services.jar"
"$tools/zipalign" -f -p 4 "$out/services.jar" "$overlay/system/framework/services.jar"

# The stubs: Play services with code, the Play Store without; both declare Google's certificate as their fake signature.
# Their own key, not the debug key: an app signed like the stub would pass the signature half of its permissions.
stub_key=$root/build/android/gms-stub.jks
[ -f "$stub_key" ] || "$java/keytool" -genkeypair -keystore "$stub_key" -storepass android -keypass android -alias stub \
  -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Tug Play services stub" >/dev/null 2>&1
sign() { "$tools/apksigner" sign --ks "$stub_key" --ks-pass pass:android --key-pass pass:android --v4-signing-enabled false --out "$2" "$1"; }
manifest() { sed "s/@GOOGLE_CERTIFICATE@/$(cat google-certificate.hex)/" "$1/AndroidManifest.xml" > "$out/$1.xml"; }
manifest stub
"$tools/aapt2" link -o "$out/gms.apk" -I "$android_jar" --manifest "$out/stub.xml"
"$java/javac" -source 11 -target 11 -nowarn -classpath "$android_jar" -d "$out/gms-classes" $(find stub/src -name '*.java')
mkdir -p "$out/gms-dex"
"$tools/d8" --min-api 33 --lib "$android_jar" --output "$out/gms-dex" $(find "$out/gms-classes" -name '*.class')
(cd "$out/gms-dex" && zip -q "$out/gms.apk" classes.dex)
mkdir -p "$overlay/system/priv-app/TugGms"
sign "$out/gms.apk" "$overlay/system/priv-app/TugGms/TugGms.apk"
manifest vending
"$tools/aapt2" link -o "$out/vending.apk" -I "$android_jar" --manifest "$out/vending.xml"
mkdir -p "$overlay/system/priv-app/TugVending"
sign "$out/vending.apk" "$overlay/system/priv-app/TugVending/TugVending.apk"
mkdir -p "$overlay/system/etc/permissions"
cp privapp-permissions-tug-gms.xml "$overlay/system/etc/permissions/"
