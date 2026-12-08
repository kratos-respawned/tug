#!/bin/bash
# The cost of a disk flush mode: boots the given build with diskFlush set to the mode, then times a small fsync loop
# on a volume, pgbench (as 07_postgres.sh), container start and npm ci on a bind mount. Needs the stack down and the
# tugbench-npmcache volume.
# usage: flush_bench.sh <build folder> <fsync|barrier|full>
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-fix} TUG_PREFIX=$1
mode=$2
source "$root/bench/scripts/tug/mem/env.sh"
stop_vm
python3 - "$TUG_HOME/config.json" "$mode" <<'PY'
import json, sys
path, mode = sys.argv[1:]
config = json.load(open(path))
config["diskFlush"] = mode
json.dump(config, open(path, "w"))
PY
start_vm
seconds() { local s e; s=$(date +%s.%N); "$@" >/dev/null 2>&1; e=$(date +%s.%N); echo "$e - $s" | bc | sed 's/^\./0./' | cut -c1-6; }
median() { tr ' ' '\n' | grep . | sort -n | awk '{v[NR]=$1} END {print v[int((NR+1)/2)]}'; }
docker run --rm -v tugbench-flush:/v alpine true >/dev/null 2>&1
echo "mode $mode, load $(sysctl -n vm.loadavg)"
echo "fsync loop, 2000 writes of 4 KiB with O_DSYNC on a volume: $(seconds docker run --rm -v tugbench-flush:/v alpine dd if=/dev/zero of=/v/f bs=4k count=2000 oflag=dsync) s"
PG_PORT=57432 zsh "$root/bench/scripts/07_postgres.sh" 1 2>&1 | grep tps | sed 's/^/pgbench: /'
starts=""; for i in $(seq 10); do starts="$starts $(seconds docker run --rm alpine true)"; done
echo "docker run --rm alpine true, median of 10: $(echo $starts | median) s ($starts)"
proj=$root/bench/tmp/proj-large
npm() { rm -rf "$proj/node_modules"; docker run --rm -v tugbench-npmcache:/root/.npm -v "$proj":/app -w /app node:24 npm ci --prefer-offline --no-audit --no-fund --loglevel=error; }
echo "npm ci on a bind mount: $(seconds npm) s"
