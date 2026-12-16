#!/bin/sh
# One snapshot of where the Mac's memory for the dev VM sits (rt-blocks.py): the guest's pages per 128 KiB block,
# then tugd's vmmap right after, joined. Usage: rt-blocks.sh <raw-prefix> ; keeps <raw-prefix>.guest and .vmmap.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android-rt}
docker --context "${TUG_CONTEXT:-tug-android-rt}" run --rm --privileged --pid=host -v "$here":/s:ro python:3.12-alpine \
  python3 /s/rt-blocks.py guest > "$1.guest"
vmmap -v -w "$(cat "$TUG_HOME/tugd.pid")" > "$1.vmmap" 2>/dev/null
python3 -I "$here/rt-blocks.py" join "$1.guest" "$1.vmmap"
