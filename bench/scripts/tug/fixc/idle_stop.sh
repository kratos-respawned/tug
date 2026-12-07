#!/bin/bash
# Whether the VM stops on its own with only the given container left, idleStopSeconds 60, no Docker client.
# usage: idle_stop.sh <build folder> <label> <docker run arguments...>
# Prints how long tugd lived after the container was set up, or that it was still up after 4 minutes.
set -u
here=$(cd "$(dirname "$0")" && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-fix} TUG_PREFIX=$1
label=$2; shift 2
source "$(dirname "$here")/mem/env.sh"
start_vm
docker rm -f $(docker ps -aq) >/dev/null 2>&1
docker run -d --name tugbench-idle "$@" >/dev/null
[ "$label" = "stopped" ] && { sleep 15; docker stop tugbench-idle >/dev/null; }
sleep 12
state=$(docker inspect -f '{{.State.Status}} restarts={{.RestartCount}}' tugbench-idle)
pid=$(tugd_pid); start=$(date +%s)
while kill -0 "$pid" 2>/dev/null && [ $(( $(date +%s) - start )) -lt 240 ]; do sleep 1; done
if kill -0 "$pid" 2>/dev/null; then verdict="VM still up after 240 s"; else verdict="VM stopped $(( $(date +%s) - start )) s after the last client left"; fi
echo "$label ($*): $state at the last check; $verdict"
start_vm
echo "  after the next boot: $(docker inspect -f '{{.State.Status}} restarts={{.RestartCount}}' tugbench-idle)"
docker rm -f tugbench-idle >/dev/null
