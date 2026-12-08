#!/bin/bash
# usage: soak.sh NAME IMAGE PORT MINUTES [docker run args...]
# The lang trial's soak (trial/stacks/lang/soak.sh: CRUD, ab, /stress in a loop, restart on a crash or hang)
# against the x86fix-pg Postgres on x86fix-net. Output: bench/tmp/x86fix/out/soak-NAME.txt.
export DOCKER_CONTEXT=tug
lang=/Users/kratos/hehe/tug/trial/stacks/lang
out=/Users/kratos/hehe/tug/bench/tmp/x86fix/out/soak-$1.txt
name=$1 image=$2 port=$3 minutes=$4; shift 4
container=x86fix-soak-$name
start() {
  docker rm -f $container >/dev/null 2>&1
  docker run -d --name $container --network x86fix-net -e DB_HOST=x86fix-pg --memory ${MEM:-1792m} --ulimit nofile=1048576:1048576 \
    -p 127.0.0.1:$port:8080 "$@" $image >/dev/null || exit 1
  t0=$(date +%s); up=0
  for i in $(seq 1 300); do curl -sf -m 2 http://127.0.0.1:$port/health >/dev/null && { up=1; break; }; sleep 1; done
  echo "started; health ok=$up after $(( $(date +%s) - t0 ))s"
}
cd $lang
{
  echo "=== soak $name image=$image minutes=$minutes args=$* start=$(date)"
  start "$@"
  end=$(( $(date +%s) + minutes * 60 )); cycle=0; failures=0; crashes=0
  while [ $(date +%s) -lt $end ]; do
    cycle=$((cycle + 1))
    python3 crud.py http://127.0.0.1:$port > /tmp/x86fix-crud-$name.txt 2>&1 || { failures=$((failures + 1)); echo "cycle $cycle CRUD FAIL: $(tail -1 /tmp/x86fix-crud-$name.txt)"; }
    ab -l -q -n 1500 -c 8 -s 60 -p ab-body.txt -T text/plain http://127.0.0.1:$port/items 2>&1 | grep -E 'Requests per second|Failed requests' | tr '\n' ' '; echo
    r=$(curl -s -m 600 -w '\nHTTP=%{http_code} TIME=%{time_total}' http://127.0.0.1:$port/stress)
    echo "$r" | tail -1 | sed "s/^/cycle $cycle stress: /"
    echo "$r" | sed '$d' | python3 -c 'import sys,json
try:
    d=json.load(sys.stdin); print("steps", json.dumps({k:v["ms"] for k,v in d.items()}))
except Exception as e: print("steps error", e)'
    state=$(docker inspect -f '{{.State.Status}} oom={{.State.OOMKilled}}' $container)
    echo "cycle $cycle state: $state; $(docker stats --no-stream --format 'cpu={{.CPUPerc}} mem={{.MemUsage}}' $container)"
    if ! curl -sf -m 5 http://127.0.0.1:$port/health >/dev/null || [ "${state%% *}" != running ]; then
      crashes=$((crashes + 1)); echo "CRASH/HANG #$crashes at cycle $cycle ($(date +%T)), $state"
      docker logs $container 2>&1 | grep -E 'SIGSEGV|SIGILL|SIGBUS|Fatal|fatal|Unhandled|qemu' | head -4 | cut -c1-200
      start "$@"
    fi
  done
  echo "cycles=$cycle crud_failures=$failures crashes_or_hangs=$crashes end=$(date)"
} > $out 2>&1
rm -f /tmp/x86fix-crud-$name.txt
docker rm -f $container >/dev/null 2>&1
