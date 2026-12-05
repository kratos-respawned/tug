#!/bin/sh
# 30 start/stop cycles through tug start and tug stop, then 30 through idle stop.
# Checks after each cycle that no bridge or vmenet interface is left beyond the starting set.
# Usage: network_cycles.sh [cycles]   (needs tug installed; sets idleStopSeconds to 3 for the idle part)
set -u
tug=/Users/kratos/hehe/tug/build/tug/bin/tug
cycles=${1:-30}
export DOCKER_CONTEXT=tug
interfaces() { ifconfig -l | tr ' ' '\n' | grep -E '^(bridge|vmenet)' | sort | tr '\n' ' '; }
settle() { for _ in 1 2 3 4 5 6 7 8 9 10; do [ "$(interfaces)" = "$1" ] && return 0; sleep 0.5; done; return 1; }
before=$(interfaces)
echo "interfaces before: $before"
fail=0
for i in $(seq "$cycles"); do
  start=$($tug start 2>&1)
  run=$(docker run --rm alpine sh -c 'ip -4 addr show eth0 | grep -o "inet [0-9.]*"; wget -q -O /dev/null http://example.com && echo outbound-ok' 2>&1 | tr '\n' ' ')
  $tug stop >/dev/null
  settle "$before" || { fail=$((fail+1)); echo "cycle $i: interfaces left: $(interfaces)"; }
  echo "start/stop $i: $start | $run"
done
config=$HOME/.tug/config.json
cp "$config" "$config.saved" 2>/dev/null || echo '{}' > "$config.saved"
echo '{ "idleStopSeconds": 3 }' > "$config"
for i in $(seq "$cycles"); do
  t0=$(python3 -c 'import time; print(time.time())')
  docker run --rm alpine true || echo "run failed"
  while pgrep -f /Users/kratos/hehe/tug/build/tug/bin/tugd >/dev/null; do sleep 0.2; done
  t1=$(python3 -c 'import time; print(time.time())')
  settle "$before" || { fail=$((fail+1)); echo "idle cycle $i: interfaces left: $(interfaces)"; }
  printf 'idle stop %s: run and idle exit in %.1f s\n' "$i" "$(echo "$t1 - $t0" | bc)"
done
mv "$config.saved" "$config"
echo "interfaces after: $(interfaces)"
echo "cycles with leftover interfaces: $fail"
