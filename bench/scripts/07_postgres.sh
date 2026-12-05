#!/bin/zsh
# Usage: DOCKER_CONTEXT=orbstack ./07_postgres.sh [runs]
# Throwaway postgres:16.4 on a named volume. pgbench -i -s 10, then -c 8 -j 4 -T 30, from inside
# the container. Never points at any other database. Host pgbench run only if pgbench exists.
runs=${1:-3}
port=${PG_PORT:-55432}
docker rm -f tugbench-pg >/dev/null 2>&1
docker run -d --name tugbench-pg -e POSTGRES_PASSWORD=bench -v tugbench-pgdata:/var/lib/postgresql/data \
  -p 127.0.0.1:$port:5432 postgres:16.4 >/dev/null
until docker exec tugbench-pg pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1; do sleep 0.5; done
sleep 2
for i in $(seq 1 $runs); do
  docker exec tugbench-pg pgbench -U postgres -h 127.0.0.1 -i -s 10 -q postgres 2>&1 | grep -E 'done in'
  docker exec tugbench-pg pgbench -U postgres -h 127.0.0.1 -c 8 -j 4 -T 30 postgres 2>&1 \
    | grep -E 'tps|latency average' | tr '\n' ' '; echo
done
if command -v pgbench >/dev/null; then
  PGPASSWORD=bench pgbench -U postgres -h 127.0.0.1 -p $port -c 8 -j 4 -T 30 postgres | grep -E 'tps|latency average'
else
  echo "host pgbench not installed, skipped"
fi
docker rm -f tugbench-pg >/dev/null
docker volume rm tugbench-pgdata >/dev/null
