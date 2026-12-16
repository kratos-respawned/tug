#!/bin/sh
# What the per-CPU page list floor costs Docker on the dev VM: the same VM switched at run time between the kernel's
# self-tuned lists (percpu_pagelist_high_fraction 0) and the floor (10000), in turn, each round timing
#   start   20 x `docker run --rm alpine true`, the median
#   fill    2 GiB written into a tmpfs by one process, then 4 x 512 MiB by four at once (all 4 CPUs allocating)
# The setting that goes first alternates with the round. Usage: rt-pcp-cost.sh [rounds] ; prints one line per round and setting.
set -eu
export DOCKER_CONTEXT=${TUG_CONTEXT:-tug-android-rt}
rounds=${1:-3}
now() { python3 -I -c 'import time; print(f"{time.time():.3f}")'; }
since() { python3 -I -c 'import sys; print(f"{float(sys.argv[2]) - float(sys.argv[1]):.3f}")' "$1" "$(now)"; }
set_fraction() { docker run --rm --privileged alpine sh -c "echo $1 > /proc/sys/vm/percpu_pagelist_high_fraction"; }
docker rm -f pcpcost >/dev/null 2>&1 || true
docker run -d --name pcpcost --tmpfs /m:size=3g alpine sleep 3600 >/dev/null
for round in $(seq "$rounds"); do
  for fraction in $([ $((round % 2)) = 1 ] && echo "0 10000" || echo "10000 0"); do
    set_fraction $fraction; sleep 5
    starts=""
    for i in $(seq 20); do s=$(now); docker run --rm alpine true; starts="$starts $(since "$s")"; done
    sorted=$(echo $starts | tr ' ' '\n' | sort -n)
    median=$(echo "$sorted" | sed -n 10p); lowest=$(echo "$sorted" | sed -n 1p); highest=$(echo "$sorted" | sed -n 20p)
    s=$(now); docker exec pcpcost dd if=/dev/zero of=/m/one bs=1M count=2048 2>/dev/null; one=$(since "$s")
    docker exec pcpcost rm /m/one
    s=$(now); docker exec pcpcost sh -c 'for n in 1 2 3 4; do dd if=/dev/zero of=/m/p$n bs=1M count=512 2>/dev/null & done; wait'; four=$(since "$s")
    docker exec pcpcost sh -c 'rm /m/p*'
    echo "round $round fraction $fraction: start median ${median} s (${lowest} to ${highest}), fill 2 GiB ${one} s, 4 x 512 MiB at once ${four} s, load $(sysctl -n vm.loadavg)"
  done
done
docker rm -f pcpcost >/dev/null
set_fraction 10000
