#!/bin/sh
# kill -9 of tugd with a container running, 10 times. After each kill the next docker command must
# start Tug again on the same subnet, and only the new VM's interfaces may exist.
# Usage: kill9_cycles.sh [cycles]   (needs tug installed)
set -u
tug=/Users/kratos/hehe/tug/build/tug/bin/tug
daemon=/Users/kratos/hehe/tug/build/tug/bin/tugd
cycles=${1:-10}
export DOCKER_CONTEXT=tug
interfaces() { ifconfig -l | tr ' ' '\n' | grep -E '^(bridge|vmenet)' | sort | tr '\n' ' '; }
$tug stop >/dev/null
sleep 1
before=$(interfaces)
echo "interfaces before: $before"
for i in $(seq "$cycles"); do
  docker run -d --name tugbench-kill9 alpine sleep 1000 >/dev/null
  pid=$(pgrep -f "^$daemon")
  kill -9 "$pid"
  sleep 1
  left=$(interfaces)
  t0=$(python3 -c 'import time; print(time.time())')
  ps=$(docker ps -a --format '{{.Names}} {{.Status}}' 2>&1 | tr '\n' ';')
  t1=$(python3 -c 'import time; print(time.time())')
  ready=$(grep "VM ready" "$HOME/.tug/tugd.log" | tail -1)
  printf 'kill %s: killed %s, 1 s later interfaces: %s| next docker ps %.2f s: %s | %s | interfaces now: %s\n' \
    "$i" "$pid" "$left" "$(echo "$t1 - $t0" | bc)" "$ps" "$ready" "$(interfaces)"
  docker rm -f tugbench-kill9 >/dev/null
done
$tug stop >/dev/null
sleep 2
echo "interfaces after stop: $(interfaces)"
