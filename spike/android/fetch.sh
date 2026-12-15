#!/bin/sh
# Downloads Waydroid's arm64_only VANILLA system and MAINLINE vendor images, checks them against the OTA feed, and unzips them.
set -eu
. "$(dirname "$0")/env.sh"
out="$root/build/android"
mkdir -p "$out/feed" "$out/system" "$out/vendor" "$images"
fetch() { # kind feed-url
  kind=$1
  curl -fsSL "$2" -o "$out/feed/$kind.json"
  set -- $(python3 -I -c '
import json, sys
r = max(json.load(open(sys.argv[1]))["response"], key=lambda e: e["datetime"])
print(r["url"], r["id"], r["size"], r["filename"])' "$out/feed/$kind.json")
  zip="$out/$kind/$4"
  # SourceForge picks a slow mirror for this Mac; netix gave 1.3 MB/s against 50 KB/s.
  [ "$(stat -f %z "$zip" 2>/dev/null || echo 0)" = "$3" ] || curl -fL --retry 3 -C - -o "$zip" "https://downloads.sourceforge.net/project/waydroid/images/$(echo "${1#*/files/images/}" | sed "s,/download$,,")?use_mirror=${MIRROR:-netix}"
  [ "$(stat -f %z "$zip")" = "$3" ] || { echo "$4: size differs from the feed" >&2; exit 1; }
  [ "$(shasum -a 256 "$zip" | cut -d' ' -f1)" = "$2" ] || { echo "$4: sha256 differs from the feed" >&2; exit 1; }
  echo "$4: size and sha256 match the feed"
  unzip -o -d "$out/$kind" "$zip" "$kind.img" >/dev/null
  cp -c "$out/$kind/$kind.img" "$images/$kind.img"
}
fetch system https://ota.waydro.id/system/lineage/waydroid_arm64_only/VANILLA.json
fetch vendor https://ota.waydro.id/vendor/waydroid_arm64_only/MAINLINE.json
ls -l "$images"
