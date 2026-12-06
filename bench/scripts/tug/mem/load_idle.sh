#!/bin/bash
# The trial's load on the user's stack from a fresh VM boot, then idle samples.
# ENGINE=orbstack_env runs it on OrbStack.
# usage: load_idle.sh <output file> [idle minutes, default 10] [sample seconds, default 15]
set -u
source "$(dirname "$0")/${ENGINE:-env}.sh"
out=${1:?output file}; minutes=${2:-10}; every=${3:-15}
note() { echo "$(date '+%T') $*" | tee -a "$out"; }

stop_vm; start_vm
docker compose -f "$STACK/compose.yaml" up -d >/dev/null 2>&1
until pg pg_isready -U postgres -q 2>/dev/null; do sleep 1; done
sleep 20
note "stack up, tugd $(tugd_pid) $(sample)"
note "load: pg_dumpall"
pg sh -c 'pg_dumpall -U postgres > /dev/null'
note "load: pgbench"
pg psql -U postgres -qc 'create database tug_trial' 2>/dev/null
pg pgbench -U postgres -i -q -s 20 tug_trial 2>&1 | tail -1
note "$(pg pgbench -U postgres -c 8 -j 4 -T 60 tug_trial 2>&1 | grep -E '^tps')"
note "load: kafka 10k"
docker exec $KAFKA kafka-producer-perf-test.sh --topic tug-load --num-records 10000 --record-size 1000 --throughput -1 \
  --producer-props bootstrap.servers=localhost:9092 2>&1 | tail -1
docker exec $KAFKA kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tug-load --from-beginning \
  --max-messages 10000 --timeout-ms 20000 >/dev/null 2>&1
note "load: docker build"
docker build -q --no-cache -t tug-load-build "$STACK/nodeapp" >/dev/null
note "load done $(sample)"
start=$(date +%s)
while :; do
  sleep "$every"
  t=$(( $(date +%s) - start ))
  note "idle t=${t}s $(sample)"
  [ "$t" -ge $((minutes * 60)) ] && break
done
