#!/bin/zsh
# Usage: ./idle.sh   Fresh boot, 2 minutes with zero containers, then host memory and idle CPU.
# Set a long idle stop first (see tug.sh), or the VM stops after 60 s.
source ${0:A:h}/tug.sh
$tug stop >/dev/null
$tug start
sleep 120
echo "== containers: $(docker ps -aq | wc -l | tr -d ' ')"
${0:A:h:h}/01_memory.sh 3
${0:A:h:h}/02_idle_cpu.sh 3 60
echo "== guest meminfo"
docker run --rm alpine sh -c 'grep -E "MemTotal|MemFree|^Cached|Slab|Shmem:" /proc/meminfo'
