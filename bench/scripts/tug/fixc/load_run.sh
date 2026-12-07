#!/bin/bash
# One memory run of a build variant on the stack in bench/tmp/fixstack, with a fresh clone of its Postgres data,
# then the agent's own lines from the console, which tugd starts afresh at each boot.
# usage: load_run.sh <variant folder> <output file> [idle minutes, default 6]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-fix} TUG_PREFIX=$1 STACK=$root/bench/tmp/fixstack
out=$2; minutes=${3:-6}
export DOCKER_HOST=unix://$TUG_HOME/docker.sock
if docker version >/dev/null 2>&1; then docker compose -f "$STACK/compose.yaml" down >/dev/null 2>&1 || true; fi
rm -rf "$STACK/pgdata"; cp -Rc "$STACK/pgdata-seed" "$STACK/pgdata"
echo "variant $1, load $(sysctl -n vm.loadavg)" > "$out"
bash "$root/bench/scripts/tug/mem/load_idle.sh" "$out" "$minutes" 15
echo "== agent" >> "$out"
grep -a "tug-agent" "$TUG_HOME/console.log" >> "$out" || true
