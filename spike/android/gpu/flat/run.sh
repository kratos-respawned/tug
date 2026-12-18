#!/bin/sh
# Builds flat.c with the NDK, pushes it to a running instance of the dev GPU tugd and runs it twice: with the
# instance's own debug.angle.feature_overrides_disabled, then with the prop empty (ANGLE's provokingVertex on), and
# puts the prop back. ANGLE reads the prop when a process starts, so each run is a new process. Each run keeps its
# context for 5 s while the script counts tugd's 128 MB Metal regions (KosmicKrisp's geometry heap, one per Vulkan
# device that had to unroll a draw). Then, for each prop value, each primitive alone (triangles, indexed triangles with
# byte indices, strip, fan), to see which of them make the heap.
# Usage: TUG_HOME=~/.tug-android-gpu spike/android/gpu/flat/run.sh [instance]; NDK and ADB override the SDK paths.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
tug="$here/../../../../build/tug-gpu/bin/tug"
name=${1:-android}
ndk=${NDK:-$HOME/Library/Android/sdk/ndk/27.0.12077973}
adb=${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}
build=$(mktemp -d)
"$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android33-clang" -O2 -Wall "$here/flat.c" -lEGL -lGLESv3 \
  -o "$build/flat"
port=$("$tug" android list --json | python3 -I -c 'import json, sys; print(next(a["adbPort"] for a in json.load(sys.stdin) if a["name"] == sys.argv[1]))' "$name")
"$adb" connect "127.0.0.1:$port" >/dev/null
"$adb" -s "127.0.0.1:$port" push "$build/flat" /data/local/tmp/flat >/dev/null
shell() { "$tug" android shell "$name" -- "$@"; }
heaps() { vmmap "$(cat "$TUG_HOME/tugd.pid")" 2>/dev/null | grep '^IOAccelerator' | grep -cE '\[ *128\.0M' || true; }
prop() { shell getprop debug.angle.feature_overrides_disabled | tr -d '\r'; }
run() {
  echo "== debug.angle.feature_overrides_disabled='$(prop)'"
  echo "128 MB Metal regions in tugd before: $(heaps)"
  shell /data/local/tmp/flat 5 & sleep 3
  echo "128 MB Metal regions in tugd while it runs: $(heaps)"
  wait $! && echo "exit 0" || echo "exit $?"
}
alone() {
  for draw in 0 1 2 3; do
    shell /data/local/tmp/flat 4 "$draw" > "$build/out" & sleep 3
    regions=$(heaps); wait $! || true
    echo "prop '$(prop)', draw $draw alone: $(grep -m1 -o '^[a-z].*triangle 0' "$build/out" | sed 's/ *triangle 0//'), $(tail -1 "$build/out"), 128 MB regions while it ran: $regions"
  done
}
kept=$(shell getprop debug.angle.feature_overrides_disabled | tr -d '\r')
echo "load $(sysctl -n vm.loadavg)"
run
alone
shell setprop debug.angle.feature_overrides_disabled ""
run
alone
shell setprop debug.angle.feature_overrides_disabled "$kept"
echo "prop put back: '$(prop)'"
