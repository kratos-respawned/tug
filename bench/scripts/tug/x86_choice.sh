#!/bin/bash
# usage: x86_choice.sh [runs]   The per-container translator: which one runs, what children and docker exec
# get, and the cost of the hand-over on process-heavy work (1000 execs of /bin/true, a 1M busybox loop).
export DOCKER_CONTEXT=tug
runs=${1:-3}
x86() { docker run --rm --platform linux/amd64 "$@"; }
seconds='s=$(cut -d" " -f1 /proc/uptime); CMD; e=$(cut -d" " -f1 /proc/uptime); awk "BEGIN{print $e - $s}"'
execs='i=0; while [ $i -lt 1000 ]; do /bin/true; i=$((i+1)); done'
loop='i=0; while [ $i -lt 1000000 ]; do i=$((i+1)); done'

echo "== who runs: seconds for a 300k busybox loop in a process, its child, docker exec with an empty environment"
echo "   (QEMU hides itself from /proc, so speed tells them apart: FEX about 0.4 s, QEMU about 2.7 s)"
short=${seconds/CMD/i=0; while [ \$i -lt 300000 ]; do i=\$((i+1)); done}
for choice in "" fex qemu; do
  label=${choice:+--label tug.x86=$choice}
  docker rm -f ttb-x86 >/dev/null 2>&1
  docker run -d --name ttb-x86 --platform linux/amd64 $label alpine sleep 120 >/dev/null
  self=$(docker exec ttb-x86 sh -c "$short")
  child=$(docker exec ttb-x86 sh -c "sh -c '$short'")
  cleared=$(docker exec ttb-x86 env -i /bin/sh -c "$short")
  echo "label=${choice:-none}: exec $self, child $child, empty environment $cleared"
done
docker rm -f ttb-x86 >/dev/null 2>&1
for r in $(seq $runs); do
  for choice in fex qemu; do
    echo "$choice execs_1000 $(x86 --label tug.x86=$choice alpine sh -c "${seconds/CMD/$execs}") shloop_1M $(x86 --label tug.x86=$choice alpine sh -c "${seconds/CMD/$loop}")"
  done
  echo "arm64 execs_1000 $(docker run --rm --platform linux/arm64 alpine sh -c "${seconds/CMD/$execs}")"
done
