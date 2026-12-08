#!/bin/zsh
# measure.sh <label> <bench args...>: a tug-gui-bench session; host and compositor CPU (% of a core) and the
# frame rate the client got, over 20 s after 8 s of warm-up.
export TUG_HOME=$HOME/.tug-frames
tug=/Users/kratos/hehe/tug-frames/build/tug/bin/tug
ctx=tug-frames
label=$1; shift
docker --context $ctx inspect probe >/dev/null 2>&1 || docker --context $ctx run -d --name probe --pid=host --privileged alpine sleep infinity >/dev/null
session=$($tug app run --image tug-gui-test -- tug-gui-bench "$@" 32)
until host=$(pgrep -f "tugapp --session $session\$"); do sleep 0.2; done
container=$($tug app windows --json | python3 -c "import json,sys; print([s['container'] for s in json.load(sys.stdin) if s['id']=='$session'][0])")
sleep 8
cpu() { ps -o utime=,stime= -p $host | awk '{n=split($1,a,"[:.]"); split($2,b,"[:.]"); print a[1]*60+a[2]+a[3]/100, b[1]*60+b[2]+b[3]/100}'; }
read u0 s0 <<< "$(cpu)"
comp=$(docker --context $ctx exec probe sh -c 'pid=$(pgrep -n tug-compositor); a=$(cut -d" " -f14,15 /proc/$pid/stat); sleep 20; b=$(cut -d" " -f14,15 /proc/$pid/stat); echo $a $b' )
read u1 s1 <<< "$(cpu)"
fps=$(docker --context $ctx logs $container 2>&1 | grep -v average | sed -n '9,28p' | awk '{s+=$1; n++} END {if (n) printf "%.1f", s/n}')
read c0u c0s c1u c1s <<< "$comp"
load=$(sysctl -n vm.loadavg | awk '{print $2}')
printf "%-14s fps %5s  host %5.1f%% (system %4.1f%%)  compositor %5.1f%%  load %s\n" "$label" "$fps" $(( (u1 + s1 - u0 - s0) * 100 / 20.0 )) $(( (s1 - s0) * 100 / 20.0 )) $(( (c1u + c1s - c0u - c0s) / 20.0 )) $load
until ! pgrep -f "tugapp --session $session\$" >/dev/null; do sleep 0.5; done
