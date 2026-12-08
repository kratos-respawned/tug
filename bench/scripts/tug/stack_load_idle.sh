#!/bin/bash
# The daily-use trial's load on the user's stack (trial/dc.sh), then 10 minutes of idle sampling.
# usage: stack_load_idle.sh <output file>
set -u
out=${1:?output file}
export DOCKER_CONTEXT=tug
dc=/Users/kratos/hehe/tug/trial/dc.sh
pg() { docker exec -e PGPASSWORD=postgres core_pg_db "$@"; }
note() { echo "$(date '+%T') $*" | tee -a "$out"; }

$dc up -d >/dev/null 2>&1
until pg pg_isready -U postgres -q; do sleep 1; done
sleep 20
tugd=$(pgrep -f /Users/kratos/hehe/tug/build/tug/bin/tugd)
note "stack up, tugd $tugd"

note "load: pg_dumpall"
pg sh -c 'pg_dumpall -U postgres > /dev/null'
note "load: pgbench"
pg psql -U postgres -qc 'create database tug_trial' 2>/dev/null
pg pgbench -U postgres -i -q -s 20 tug_trial 2>&1 | tail -1
pg pgbench -U postgres -c 8 -j 4 -T 60 tug_trial 2>&1 | grep -E '^tps'
note "load: kafka 10k"
docker exec kafka kafka-producer-perf-test.sh --topic tug-load --num-records 10000 --record-size 1000 --throughput -1 \
  --producer-props bootstrap.servers=localhost:9092 2>&1 | tail -1
docker exec kafka kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tug-load --from-beginning \
  --max-messages 10000 --timeout-ms 20000 >/dev/null 2>&1
note "load: docker build"
docker build -q --no-cache -t tug-load-build /Users/kratos/hehe/tug/trial/nodeapp >/dev/null
note "load done"

cpu_seconds() { ps -o time= -p "$tugd" | awk -F'[:.]' '{ if (NF==3) print $1*60+$2+$3/100; else print $1*3600+$2*60+$3+$4/100 }'; }
last=$(cpu_seconds); last_at=$(date +%s)
for t in $(seq 15 15 600); do
  sleep $((last_at + 15 - $(date +%s)))
  now=$(cpu_seconds); now_at=$(date +%s)
  cpu=$(echo "$now $last $now_at $last_at" | awk '{ printf "%.1f", ($1-$2)/($3-$4)*100 }')
  last=$now; last_at=$now_at
  footprint=$(footprint -p "$tugd" 2>/dev/null | awk '/phys_footprint:/{print $2 $3}')
  resident=$(vmmap --summary "$tugd" 2>/dev/null | awk '/^shared memory/{print $4}')
  guest=$(pg awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} /^MemFree/{f=$2} END{printf "used=%.2fG free=%.2fG", (t-a)/1048576, f/1048576}' /proc/meminfo)
  note "idle t=${t}s footprint=$footprint guest_resident=$resident $guest cpu=${cpu}%"
done
