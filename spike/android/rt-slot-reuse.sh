#!/bin/sh
# Run 7: a cold boot into the slot of an instance that died a few seconds before, so the new Android's Wayland
# connection lands while the dead one's app session is being ended for idleness (3 s with no client, checked each
# second). One VM: android stays running in slot 0. Each try kills the spare, stops the instance in slot 1 (the
# first time that is the spare), waits d seconds, cold boots the next one there and checks Settings' window with
# rt-boot.sh. d steps through 2.5 to 5.5 s. A miss saves its evidence as rt-window-loop.sh does.
# Usage: rt-slot-reuse.sh <tries> ; writes into $out (default bench/results/android-phase1d/run7).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/rt-window-loop.sh" lib

round=reuse
fresh
try android cold
previous=.spare
for i in $(seq "$1"); do
  wait_spare_frozen
  delay=$(python3 -I -c "print(2.5 + 0.25 * ($i % 13))")
  if [ "$previous" = .spare ]; then
    vm "runc --root /run/tug/android/runc kill --all android-slot1 KILL"
  else
    kill_spare; "$tug" android stop "$previous"
  fi
  vm "sleep $delay; rm -rf /var/lib/tug/android/instances/$previous"
  round=reuse-$i-$delay
  try "r$i" cold
  previous=r$i
done
