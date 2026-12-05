#!/bin/bash
# Reads of a volume with the guest page cache dropped (the Mac's own cache still holds data.img), and pgbench.
export DOCKER_CONTEXT=tug
drop() { docker run --rm --privileged alpine sh -c 'sync; echo 3 > /proc/sys/vm/drop_caches'; }
docker run --rm -v tugtest-speed:/v alpine sh -c '[ -f /v/f ] || dd if=/dev/urandom of=/v/f bs=1M count=2048 2>/dev/null'
for run in 1 2 3; do
  drop
  docker run --rm -v tugtest-speed:/v alpine sh -c 'dd if=/v/f of=/dev/null bs=1M 2>&1 | sed -n "s/.*copied, /cold read 2 GB: /p"'
  drop
  docker run --rm -v tugtest-speed:/v alpine sh -c 'dd if=/v/f of=/dev/null bs=4k skip=100000 count=20000 2>&1 | sed -n "s/.*copied, /cold read of 80 MB in 4 KiB blocks: /p"'
done
docker rm -f tugtest-pg >/dev/null 2>&1
docker run -d --name tugtest-pg -e POSTGRES_PASSWORD=p -v tugtest-pgdata:/var/lib/postgresql/data postgres:16.4 >/dev/null
until docker exec tugtest-pg pg_isready -q -U postgres 2>/dev/null; do sleep 1; done; sleep 2
docker exec tugtest-pg sh -c 'psql -U postgres -qtc "select 1 from pg_database where datname=\$\$b\$\$" | grep -q 1 || (createdb -U postgres b && pgbench -U postgres -i -q -s 50 b)' 2>&1 | tail -1
for run in 1 2 3; do
  drop
  docker exec tugtest-pg pgbench -U postgres -S -c 8 -j 4 -T 15 b 2>/dev/null | awk '/^tps/{print "pgbench select-only after cache drop: " $3}'
  docker exec tugtest-pg pgbench -U postgres -c 8 -j 4 -T 15 b 2>/dev/null | awk '/^tps/{print "pgbench tpcb: " $3}'
done
docker rm -f tugtest-pg >/dev/null
