#!/bin/bash
# How long Tug's vmenet interface outlives tugd when it stops. `tug stop` takes the same path as an idle
# stop, also when containers with a restart policy would keep the VM busy. usage: vmnet_after_stop.sh [cycles]
tug=/Users/kratos/hehe/tug/build/tug/bin/tug
tugd() { pgrep -f '^/Users/kratos/hehe/tug/build/tug/bin/tugd' >/dev/null; }
interfaces() { ifconfig -l | tr ' ' '\n' | grep -c '^vmenet'; }
$tug stop >/dev/null
while tugd; do sleep 0.1; done
before=$(interfaces)
for cycle in $(seq 1 "${1:-10}"); do
  $tug start >/dev/null
  $tug stop >/dev/null &
  while tugd; do sleep 0.02; done
  gone=$(date +%s%N)
  while [ "$(interfaces)" -gt "$before" ]; do sleep 0.02; done
  echo "cycle $cycle: interface gone $(( ($(date +%s%N) - gone) / 1000000 )) ms after tugd exited"
  wait
done
