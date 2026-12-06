#!/bin/zsh
# Usage: TUG_HOME=~/.tug-<name> ./bind_cache.sh [runs] [gap seconds] [quiet minutes]   Whether a tar repeated on a
# bind mount keeps its file cache, and whether the cache goes back once the mount is quiet. Needs a VM started with
# perf_vm.sh and a libkrun built with fs-stats.patch, a container int-probe (alpine, running) and node_modules in
# bench/tmp/proj-large. Prints each tar's time, the READ requests tugd served for it and the guest's file cache in MiB.
home=${TUG_HOME:?TUG_HOME}
export DOCKER_CONTEXT=${${home:t}#.}
proj=${0:A:h:h:h:h}/tmp/proj-large
runs=${1:-8}; gap=${2:-30}; quiet=${3:-4}
zmodload zsh/datetime
reads() { awk '$2 == 15 {print $4}' $home/fs-stats.txt }
cache() { docker exec int-probe awk '/^(Cached|Active\(file\)|Inactive\(file\)):/ {printf "%s%d ", $1, $2 / 1024}' /proc/meminfo }
tar_run() {
  sleep 1.5; local before=$(reads) start=$EPOCHREALTIME
  docker run --rm -v $proj:/app:ro -w /app alpine sh -c 'tar cf - node_modules | wc -c' >/dev/null
  local took=$(( EPOCHREALTIME - start )); sleep 1.5
  echo "$(date +%T) $1 tar $(printf %.2f $took) s READ=$(( $(reads) - before )) $(cache)load $(sysctl -n vm.loadavg | cut -d' ' -f2)"
}
for i in $(seq $runs); do tar_run run$i; sleep $gap; done
for (( minute = 1; minute <= quiet; minute++ )); do sleep 60; echo "$(date +%T) quiet minute $minute $(cache)"; done
tar_run after-quiet
