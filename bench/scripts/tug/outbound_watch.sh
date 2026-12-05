#!/bin/sh
# Usage: outbound_watch.sh [minutes]   Tests outbound HTTP from a container every 30 s with the VM kept up.
export DOCKER_CONTEXT=tug
docker run -d --name tugbench-keepalive alpine sleep 100000 >/dev/null
end=$(( $(date +%s) + ${1:-20} * 60 ))
while [ "$(date +%s)" -lt "$end" ]; do
  result=$(docker exec tugbench-keepalive sh -c 'timeout 4 wget -q -O /dev/null http://1.1.1.1 && echo ok || echo FAIL')
  echo "$(date -u +%T) $result en0=$(ipconfig getifaddr en0) default=$(route -n get default 2>/dev/null | awk '/interface/{print $2}')"
  sleep 30
done
docker rm -f tugbench-keepalive >/dev/null
