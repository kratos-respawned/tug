#!/bin/sh
# Quits SuperTuxKart and samples tugd's Metal memory and footprint every 15 s for 2 minutes. Usage: after-game.sh <out file>.
set -u
export DOCKER_HOST=unix://$TUG_HOME/docker.sock
pid=$(cat "$TUG_HOME/tugd.pid")
sample() { footprint "$pid" | awk -v t="$1" '/IOAccelerator \(graphics\)/ {g=$1" "$2} /phys_footprint:/ {f=$2" "$3} END {print t" s  Metal "g"  footprint "f}'; }
{
  echo "load $(sysctl -n vm.loadavg); $(memory_pressure | tail -1)"
  sample race
  docker exec waydroid lxc-attach -P /var/lib/waydroid/lxc -n waydroid --clear-env -- /system/bin/am force-stop org.supertuxkart.stk
  for t in 0 15 30 45 60 75 90 105 120; do sample $t; sleep 15; done
} | tee "$1"
