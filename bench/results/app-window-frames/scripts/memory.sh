#!/bin/zsh
# memory.sh <label>: restart the tug-frames VM with build/tug/bin/tugd as it is, idle 60 s, then tugd's footprint and the VM's used memory.
cd /Users/kratos/hehe/tug-frames
export TUG_HOME=~/.tug-frames
zsh bench/scripts/tug/perf_vm.sh stop >/dev/null 2>&1
zsh bench/scripts/tug/perf_vm.sh start >/dev/null 2>&1
docker --context tug-frames start probe >/dev/null 2>&1 || docker --context tug-frames run -d --name probe --pid=host --privileged alpine sleep infinity >/dev/null
sleep 60
pid=$(cat ~/.tug-frames/started.pid)
foot=$(top -l 1 -pid $pid -stats mem | tail -1)
used=$(docker --context tug-frames exec probe awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {print int((t-a)/1024)}' /proc/meminfo)
total=$(docker --context tug-frames exec probe awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
echo "$1 tugd footprint $foot, VM used ${used} MiB of ${total} MiB, frames mount: $(docker --context tug-frames exec probe grep -c frames /proc/1/mounts)"
