#!/bin/bash
# What the next burst of work costs after an idle period in which memory went back: pg_dumpall of every
# database and npm ci on a bind mount, each timed twice in a row. The first is the cold one.
# usage: rewarm.sh   (stack running and idle for some minutes)
set -u
source "$(dirname "$0")/${ENGINE:-env}.sh"
seconds() { local s e; s=$(date +%s.%N); "$@" >/dev/null 2>&1; e=$(date +%s.%N); echo "$e - $s" | bc; }
echo "before: $(sample | cut -d' ' -f1,4-8)"
echo "pg_dumpall, first then second: $(seconds pg sh -c 'pg_dumpall -U postgres > /dev/null') $(seconds pg sh -c 'pg_dumpall -U postgres > /dev/null') s"
proj=$root/bench/tmp/proj-large
npm() { rm -rf "$proj/node_modules"; docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm -v "$proj":/app -w /app node:24 npm ci --prefer-offline --no-audit --no-fund --loglevel=error; }
echo "npm ci on a bind mount, first then second: $(seconds npm) $(seconds npm) s"
echo "fill 2 GiB of memory, first then second: $(seconds docker run --rm --tmpfs /m:size=3g alpine dd if=/dev/zero of=/m/f bs=1M count=2048) $(seconds docker run --rm --tmpfs /m:size=3g alpine dd if=/dev/zero of=/m/f bs=1M count=2048) s"
echo "after: $(sample | cut -d' ' -f1,4-8)"
