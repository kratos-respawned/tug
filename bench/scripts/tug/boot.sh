#!/bin/zsh
# Usage: ./boot.sh [runs]   Cold start: from no tugd process to the answer of `docker ps`, which
# makes launchd start tugd and boot the VM. Then the time `tug stop` takes. Needs `tug install`.
source ${0:A:h}/tug.sh
zmodload zsh/datetime
runs=${1:-5}
$tug stop >/dev/null
for i in $(seq 1 $runs); do
  sleep 2  # launchd waits ThrottleInterval (1 s) before starting a job that just exited
  t0=$EPOCHREALTIME
  docker ps >/dev/null
  ready=$(( EPOCHREALTIME - t0 ))
  t1=$EPOCHREALTIME
  $tug stop >/dev/null
  printf "run %d cold_docker_ps %.3f stop %.3f\n" $i $ready $(( EPOCHREALTIME - t1 ))
done
