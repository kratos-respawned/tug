#!/bin/sh
# Usage: restart_outbound.sh [cycles]   tug stop, 1 s pause, then outbound HTTP from a container and from the Mac.
export DOCKER_CONTEXT=tug
tug=/Users/kratos/hehe/tug/build/tug/bin/tug
for i in $(seq "${1:-10}"); do
  $tug stop >/dev/null; sleep 1
  guest=$(docker run --rm alpine sh -c 'for u in http://1.1.1.1 http://example.com; do timeout 4 wget -q -O /dev/null $u 2>/dev/null && printf "ok " || printf "FAIL "; done')
  mac=$(for u in http://1.1.1.1 http://example.com; do curl -s -o /dev/null -m 4 $u && printf "ok " || printf "FAIL "; done)
  echo "$(date -u +%T) restart $i: guest $guest| mac $mac| $(grep 'VM ready' ~/.tug/tugd.log | tail -1 | awk '{print $5}')"
done
