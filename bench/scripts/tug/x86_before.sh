#!/bin/bash
# usage: x86_before.sh [runs]   1000 execs and a 1M busybox loop in an amd64 alpine under the VM-wide
# translator, for the cost before per-container choice existed. Switch with x86/translator.sh.
export DOCKER_CONTEXT=tug
seconds='s=$(cut -d" " -f1 /proc/uptime); CMD; e=$(cut -d" " -f1 /proc/uptime); awk "BEGIN{print $e - $s}"'
execs='i=0; while [ $i -lt 1000 ]; do /bin/true; i=$((i+1)); done'
loop='i=0; while [ $i -lt 1000000 ]; do i=$((i+1)); done'
for r in $(seq ${1:-3}); do
  echo "execs_1000 $(docker run --rm --platform linux/amd64 alpine sh -c "${seconds/CMD/$execs}") shloop_1M $(docker run --rm --platform linux/amd64 alpine sh -c "${seconds/CMD/$loop}")"
done
