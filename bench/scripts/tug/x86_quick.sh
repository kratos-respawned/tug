#!/bin/bash
# usage: x86_quick.sh IMAGE PORT [docker run args...]   Starts a lang trial server, runs crud.py three times
# and /stress once, and says whether it survived: the fast way the .NET crash shows (lang finding F6).
export DOCKER_CONTEXT=tug
lang=/Users/kratos/hehe/tug/trial/stacks/lang
image=$1 port=$2; shift 2
docker rm -f ttb-quick >/dev/null 2>&1
docker run -d --name ttb-quick --network ttb-net --memory 1792m --ulimit nofile=1048576:1048576 -p 127.0.0.1:$port:8080 "$@" $image >/dev/null
for i in $(seq 1 240); do curl -sf -m 2 http://127.0.0.1:$port/health >/dev/null && break; sleep 1; done
start=$(date +%s); ok=0
for round in 1 2 3; do
  (cd $lang && python3 crud.py http://127.0.0.1:$port >/dev/null 2>&1) && ok=$((ok + 1))
done
stress=$(curl -s -m 600 -o /dev/null -w '%{http_code}' http://127.0.0.1:$port/stress)
state=$(docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}}' ttb-quick)
echo "$* crud_ok=$ok/3 stress=$stress state=$state seconds=$(( $(date +%s) - start ))"
docker logs ttb-quick 2>&1 | grep -E 'AccessViolation|SIGSEGV|SIGILL|Fatal' | head -1 | cut -c1-150
docker rm -f ttb-quick >/dev/null 2>&1
