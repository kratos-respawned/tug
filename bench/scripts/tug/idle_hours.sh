#!/bin/bash
# The trial's load on the user's stack once, then a sample every 5 minutes until stopped.
# usage: idle_hours.sh <output file> [skip-load]
set -u
out=${1:?output file}
export DOCKER_CONTEXT=tug
dc=/Users/kratos/hehe/tug/trial/dc.sh
pg() { docker exec -e PGPASSWORD=postgres core_pg_db "$@"; }
note() { echo "$(date '+%F %T') $*" >> "$out"; }

if [ "${2:-}" != skip-load ]; then
  $dc up -d >/dev/null 2>&1
  until pg pg_isready -U postgres -q; do sleep 1; done
  sleep 20
  note "load: pg_dumpall, pgbench, kafka 10k, docker build"
  pg sh -c 'pg_dumpall -U postgres > /dev/null'
  pg psql -U postgres -qc 'create database tug_trial' 2>/dev/null
  pg pgbench -U postgres -i -q -s 20 tug_trial >/dev/null 2>&1
  note "$(pg pgbench -U postgres -c 8 -j 4 -T 60 tug_trial 2>&1 | grep -E '^tps')"
  docker exec kafka kafka-producer-perf-test.sh --topic tug-load --num-records 10000 --record-size 1000 --throughput -1 \
    --producer-props bootstrap.servers=localhost:9092 >/dev/null 2>&1
  docker exec kafka kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tug-load --from-beginning \
    --max-messages 10000 --timeout-ms 20000 >/dev/null 2>&1
  docker build -q --no-cache -t tug-load-build /Users/kratos/hehe/tug/trial/nodeapp >/dev/null
  note "load done"
fi
start=$(date +%s)
while true; do
  tugd=$(pgrep -f /Users/kratos/hehe/tug/build/tug/bin/tugd | head -1)
  [ -z "$tugd" ] && { note "tugd gone"; exit 0; }
  footprint=$(footprint -p "$tugd" 2>/dev/null | awk '/phys_footprint:/{print $2 $3}')
  resident=$(vmmap --summary "$tugd" 2>/dev/null | awk '/^shared memory/{print $4}')
  vmfoot=$(vmmap --summary "$tugd" 2>/dev/null | awk -F: '/^Physical footprint:/{gsub(/ /,"",$2); print $2}')
  rss=$(ps -o rss= -p "$tugd" | awk '{printf "%.0fM", $1/1024}')
  guest=$(pg sh -c 'cat /proc/meminfo; echo BUDDY; cat /proc/buddyinfo; echo VMSTAT; grep -E "^(compact_stall|compact_success|compact_migrate_scanned|pgsteal_proactive|pgsteal_direct|pgsteal_kswapd|pgfault) " /proc/vmstat' 2>/dev/null | awk '
    /^BUDDY/{m=1; next} /^VMSTAT/{m=2; next}
    m==0 {v[$1]=$2}
    m==1 {for (i=5; i<=NF; i++) { b=$i*4*2^(i-5); if (i-5 < 7) small+=b; else big+=b }}
    m==2 {s=s" "$1"="$2}
    END {printf "used=%.0fM free=%.0fM cache=%.0fM anon=%.0fM shmem=%.0fM slab=%.0fM(unrecl %.0fM) pagetables=%.0fM free_small=%.0fM free_512k_up=%.0fM%s",
      (v["MemTotal:"]-v["MemAvailable:"])/1024, v["MemFree:"]/1024, v["Cached:"]/1024, v["AnonPages:"]/1024, v["Shmem:"]/1024,
      v["Slab:"]/1024, v["SUnreclaim:"]/1024, v["PageTables:"]/1024, small/1024, big/1024, s}')
  note "t=$(( ($(date +%s) - start) / 60 ))min footprint=$footprint vmmap_footprint=$vmfoot guest_resident=$resident rss=$rss $guest"
  sleep 300
done
