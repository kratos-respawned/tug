#!/bin/bash
# usage: quick.sh IMAGE PORT [docker run args...] [-- command...]   Starts a lang trial server (trial/stacks/lang),
# runs crud.py three times and /stress once, and says whether it survived. The .NET crash under FEX shows this way
# in seconds. A command after -- replaces the image's, to run the server under a FEX binary from a bind mount.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
lang=/Users/kratos/hehe/tug/trial/stacks/lang
image=$1 port=$2; shift 2
args=(); while [ $# -gt 0 ] && [ "$1" != -- ]; do args+=("$1"); shift; done; shift
docker rm -f x86fix-quick >/dev/null 2>&1
docker run -d --name x86fix-quick --network x86fix-net -e DB_HOST=x86fix-pg --memory 1792m --ulimit nofile=1048576:1048576 \
  -p 127.0.0.1:$port:8080 "${args[@]}" $image "$@" >/dev/null
for i in $(seq 1 240); do curl -sf -m 2 http://127.0.0.1:$port/health >/dev/null && break; sleep 1; done
start=$(date +%s); ok=0
for round in 1 2 3; do
  (cd $lang && python3 crud.py http://127.0.0.1:$port >/dev/null 2>&1) && ok=$((ok + 1))
done
stress=$(curl -s -m 600 -o /dev/null -w '%{http_code}' http://127.0.0.1:$port/stress)
state=$(docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}}' x86fix-quick)
echo "${args[*]} $* crud_ok=$ok/3 stress=$stress state=$state seconds=$(( $(date +%s) - start ))"
docker logs x86fix-quick 2>&1 | grep -E 'AccessViolation|SIGSEGV|SIGILL|Fatal|qemu:' | head -1 | cut -c1-150
docker rm -f x86fix-quick >/dev/null 2>&1
