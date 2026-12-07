#!/bin/bash
# Repeated work after a load run, on the stack load_run.sh left up: pg_dumpall of every database every 30 s for
# 5 minutes (Postgres data on a bind mount), then npm ci on a bind mount, a 90 s pause, and npm ci again.
# usage: repeat_work.sh <build folder>   (the VM load_run.sh started is still running that build)
set -u
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-fix} TUG_PREFIX=$1
source "$(dirname "$here")/mem/env.sh"
seconds() { local s e; s=$(date +%s.%N); "$@" >/dev/null 2>&1; e=$(date +%s.%N); echo "$e - $s" | bc | sed 's/^\./0./' | cut -c1-5; }
dumps=""
for i in $(seq 10); do
  dumps="$dumps $(seconds pg sh -c 'pg_dumpall -U postgres > /dev/null')"
  sleep 25
done
echo "pg_dumpall every 30 s:$dumps"
proj=$root/bench/tmp/proj-large
npm() { rm -rf "$proj/node_modules"; docker run --rm -v tugbench-npmcache:/root/.npm -v "$proj":/app -w /app node:24 npm ci --prefer-offline --no-audit --no-fund --loglevel=error; }
first=$(seconds npm); sleep 90
echo "npm ci, then again after a 90 s pause: $first $(seconds npm)"
echo "footprint at the end: $(sample | cut -d' ' -f1,4)"
