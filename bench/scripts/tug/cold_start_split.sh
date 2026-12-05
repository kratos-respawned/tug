#!/bin/zsh
# Usage: cold_start_split.sh RUNS   Stops the VM, times a cold `docker ps`, then splits the time with
# the tugd log, the guest's boot clock and dockerd's own log.
zmodload zsh/datetime
export DOCKER_CONTEXT=tug
tug=/Users/kratos/hehe/tug/build/tug/bin/tug
for run in $(seq ${1:-3}); do
  $tug stop >/dev/null 2>&1; sleep 3
  lines=$(wc -l < ~/.tug/tugd.log)
  t0=$EPOCHREALTIME
  docker ps -q >/dev/null
  t1=$EPOCHREALTIME
  sleep 2
  ready=$(tail -n +$((lines + 1)) ~/.tug/tugd.log | sed -n 's/.*VM ready.* in \([0-9.]*\) s$/\1/p' | head -1)
  docker run --rm --privileged --pid=host alpine nsenter -t 1 -m sh -c '
    now=$(date +%s.%N); up=$(cut -d" " -f1 /proc/uptime)
    awk -v boot=$(echo "$now $up" | awk "{printf \"%.3f\", \$1-\$2}") -F"\"" "
      /msg=\"Starting up\"/{s=\$2} /Restoring containers: start/{r=\$2} /Loading containers: done/{l=\$2}
      /Initializing buildkit/{b=\$2} /Completed buildkit/{c=\$2} /API listen/{a=\$2}
      END{print \"boot_wall\", boot; print \"dockerd_start\", s; print \"restore_start\", r; print \"restore_done\", l; print \"buildkit_start\", b; print \"buildkit_done\", c; print \"api\", a}
    " /var/log/dockerd.log' > /tmp/.ttb-split.$$ 2>/dev/null
  python3 - "$t0" "$t1" "$ready" /tmp/.ttb-split.$$ <<'PY'
import sys, datetime
t0, t1, ready = float(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
v = {}
for line in open(sys.argv[4]):
    k, *rest = line.split()
    if not rest: continue
    x = rest[0]
    v[k] = float(x) if k == "boot_wall" else datetime.datetime.fromisoformat(x.replace("Z", "+00:00")[:26] + "+00:00").timestamp()
rel = lambda k: v[k] - t0
print(f"docker ps {t1-t0:.3f} s | VM ready {ready} s | guest kernel start {rel('boot_wall'):.3f} | dockerd start {rel('dockerd_start'):.3f} | restore {v['restore_done']-v['restore_start']:.3f} s | buildkit {v['buildkit_done']-v['buildkit_start']:.3f} s | api {rel('api'):.3f}")
PY
  rm -f /tmp/.ttb-split.$$
done
