#!/bin/zsh
# disk_watch.sh <seconds> <label>: the internal disk's written bytes every 10 s, tugd's own disk writes, load.
tugd=$(cat ~/.tug-frames/started.pid)
w() { ioreg -c IOBlockStorageDriver -r -w 0 -d 1 | grep -o '"Bytes (Write)"=[0-9]*' | tail -1 | cut -d= -f2; }
start=$(w); t0=$(./written $tugd | cut -d' ' -f1); prev=$start
for i in $(seq 1 $(( $1 / 10 ))); do
  sleep 10
  now=$(w); echo "$2 $((i*10))s disk $(( (now - prev) / 10 / 1024 )) KB/s load $(sysctl -n vm.loadavg | awk '{print $2}')"; prev=$now
done
end=$(w); t1=$(./written $tugd | cut -d' ' -f1)
echo "$2 total disk $(( (end - start) / $1 / 1024 )) KB/s, tugd wrote $(( (t1 - t0) / $1 / 1024 )) KB/s"
