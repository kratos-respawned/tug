#!/bin/zsh
# Usage: [DOCKER_CONTEXT=orbstack] ./net_latency.sh [runs]   HTTP through a published port to nginx, as
# bench/baseline.md: ab with one connection per request, 1000 at c=1 and 20,000 at c=16. Port 57330.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug-perf}
runs=${1:-5}
docker rm -f tugbench-nginx >/dev/null 2>&1
docker run -d --name tugbench-nginx -p 127.0.0.1:57330:80 nginx:alpine >/dev/null
until curl -s -o /dev/null http://127.0.0.1:57330/; do sleep 0.2; done
echo "== $DOCKER_CONTEXT, load $(sysctl -n vm.loadavg)"
for i in $(seq $runs); do
  ab -q -n 1000 -c 1 http://127.0.0.1:57330/ 2>&1 | awk '/Time per request.*\(mean\)$/ {printf "c=1 %s ms   ", $4}'
  ab -q -n 20000 -c 16 http://127.0.0.1:57330/ 2>&1 | awk '/Requests per second/ {printf "c=16 %s req/s ", $4} /Failed requests/ {printf "failed %s", $3} END {print ""}'
done
docker rm -f tugbench-nginx >/dev/null
