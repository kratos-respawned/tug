#!/bin/bash
# usage: starts.sh IMAGE RUNS [docker run args...]
# Fresh starts of a lang trial server, each driven by crud.py and 3000 POSTs while its code is still being compiled.
# Needs the x86fix-pg Postgres on x86fix-net, as soak.sh does.
export DOCKER_CONTEXT=tug
cd /Users/kratos/hehe/tug/trial/stacks/lang
image=$1 runs=$2; shift 2
crashes=0
for run in $(seq 1 $runs); do
  docker rm -f x86fix-starts >/dev/null 2>&1
  docker run -d --name x86fix-starts --network x86fix-net -e DB_HOST=x86fix-pg --memory 1792m --ulimit nofile=1048576:1048576 \
    -p 127.0.0.1:18319:8080 "$@" $image >/dev/null || exit 1
  for i in $(seq 1 120); do curl -sf -m 2 http://127.0.0.1:18319/health >/dev/null && break; sleep 1; done
  crud=$(python3 crud.py http://127.0.0.1:18319 2>&1 | tail -1 | cut -c1-120)
  ab -l -q -n 3000 -c 8 -s 30 -p ab-body.txt -T text/plain http://127.0.0.1:18319/items 2>&1 | grep -E 'Failed requests|Requests per second' | tr '\n' ' '
  state=$(docker inspect -f '{{.State.Status}}' x86fix-starts)
  fatal=$(docker logs x86fix-starts 2>&1 | grep -E 'fatal error|SIGSEGV|SIGILL|Unhandled exception|qemu:' | head -1 | cut -c1-120)
  [ "$state" = running ] && [ -z "$fatal" ] || crashes=$((crashes + 1))
  echo "run $run: $state $fatal | $crud"
done
docker rm -f x86fix-starts >/dev/null 2>&1
echo "$crashes crashes in $runs fresh starts"
