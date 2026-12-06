#!/bin/bash
# The checks a memory change must not make slower, on a freshly booted VM with no stack: container
# start, the bind mount benchmark and pgbench on a volume.
# usage: TUG_HOME=<state folder> TUG_PREFIX=<build> costs.sh <docker context of that state folder> <label>
set -u
source "$(dirname "$0")/env.sh"
context=${1:?docker context}; label=${2:?label}
stop_vm; start_vm
sleep 5
export DOCKER_CONTEXT=$context
unset DOCKER_HOST
echo "== $label: $(date '+%T'), boot footprint $("$procmem" "$(tugd_pid)" | cut -d' ' -f1) MB"
zsh "$root/bench/scripts/03_latency.sh" 10 | grep -E "^(run|version|ps):"
zsh "$root/bench/scripts/tug/bind_bench.sh" "$label" 3 | tail -3
PG_PORT=57432 zsh "$root/bench/scripts/07_postgres.sh" 2 | grep tps
