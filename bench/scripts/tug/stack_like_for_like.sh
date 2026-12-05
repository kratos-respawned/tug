#!/bin/zsh
# Usage: stack_like_for_like.sh <cpus> <memoryMiB>   The six service test stack, idle 2 minutes, then memory and CPU as in baseline.md.
source ${0:A:h}/tug.sh
echo "{ \"idleStopSeconds\": 3600, \"cpus\": $1, \"memoryMiB\": $2 }" > ~/.tug/config.json
$tug stop >/dev/null
uptime
top -l 2 -o cpu -n 6 -stats command,cpu | tail -6 | tr -s ' ' | tr '\n' ';'; echo
docker compose -f $tug_root/bench/compose/stack/compose.yaml up -d --wait 2>&1 | tail -2
sleep 120
echo "== containers running: $(docker ps -q | wc -l | tr -d ' ')"
${0:A:h:h}/01_memory.sh 3
${0:A:h:h}/02_idle_cpu.sh 3 60
docker run --rm --privileged --pid=host alpine nsenter -t 1 -m sh -c 'free -m; nproc'
docker compose -f $tug_root/bench/compose/stack/compose.yaml down 2>&1 | tail -1
