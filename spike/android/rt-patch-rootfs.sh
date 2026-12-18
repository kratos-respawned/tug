#!/bin/sh
# Writes freshly built guest files into build/guest/rootfs.img in place, without guest/rootfs/build.sh's package
# downloads, and makes it the disk the dev tugd clones at its next start. Each argument is <file on the Mac>:<path in
# the root disk>. Usage: rt-patch-rootfs.sh build/guest/tug-agent:/usr/bin/tug-agent ...
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
context=${BUILD_CONTEXT:-orbstack}
script=""
mounts=""
n=0
for pair in "$@"; do
  from=$(cd "$(dirname "${pair%%:*}")" && pwd)/$(basename "${pair%%:*}")
  to=${pair#*:}
  mounts="$mounts -v $from:/in/$n:ro"
  script="$script
rm $to
write /in/$n $to
sif $to mode 0100$( [ -x "$from" ] && echo 755 || echo 644 )"
  n=$((n + 1))
done
printf '%s\n' "$script" > "$root/build/guest/.patch-rootfs.cmds"
docker --context "$context" run --rm --sysctl net.ipv6.conf.all.disable_ipv6=1 $mounts \
  -v "$root/build/guest":/out alpine:latest sh -euc '
    apk add -q e2fsprogs-extra e2fsprogs
    debugfs -w -f /out/.patch-rootfs.cmds /out/rootfs.img 2>&1 | grep -v "^debugfs" || true
    e2fsck -fn /out/rootfs.img >/dev/null'
rm "$root/build/guest/.patch-rootfs.cmds"
rm -f "$root/build/tug/share/tug/rootfs.img"
cp -c "$root/build/guest/rootfs.img" "$root/build/tug/share/tug/rootfs.img"
