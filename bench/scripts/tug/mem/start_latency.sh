#!/bin/bash
# Container start on a freshly booted VM with no containers: 40 runs of `docker run --rm alpine true`.
# usage: TUG_HOME=<state folder> TUG_PREFIX=<build> start_latency.sh <label>
source "$(dirname "$0")/env.sh"
stop_vm; start_vm
docker run --rm alpine true
sleep 45
for i in $(seq 1 40); do s=$(date +%s.%N); docker run --rm alpine true; e=$(date +%s.%N); echo "$e - $s" | bc; done | sort -g \
  | awk -v label="$1" '{a[NR]=$1} END {printf "%s n=%d median=%.4f min=%.4f max=%.4f\n", label, NR, (a[20]+a[21])/2, a[1], a[NR]}'
stop_vm
