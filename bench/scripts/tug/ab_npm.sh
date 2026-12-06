#!/bin/zsh
# Usage: ./ab_npm.sh <rounds> <name=kernel,libkrun.dylib[,guest command]>...   Alternates the given builds on the perf VM
# (perf_vm.sh) and runs npm ci on the bind mount once warm and once timed per round, so builds are
# compared under the same load. Prints the run time and how long npm's main thread waited for a CPU.
root=${0:A:h:h:h:h}; rounds=$1; shift
export TUG_HOME=$HOME/.tug-perf
for round in $(seq $rounds); do
  for build in "$@"; do
    name=${build%%=*}; parts=("${(@s:,:)${build#*=}}")
    ${0:A:h}/perf_vm.sh stop
    cp -c $parts[1] $root/build/tug/share/tug/kernel
    ${0:A:h}/perf_vm.sh start $parts[2] >/dev/null
    [[ -n $parts[3] ]] && docker --context tug-perf run --rm --privileged alpine sh -c "$parts[3]"
    ${0:A:h}/npm_threads.sh bind >/dev/null
    out=$(${0:A:h}/npm_threads.sh bind)
    echo "$name $(print -r -- $out | awk '/npm ci/ {t=$4} $1=="npm" {w=$9} /libuv/ {c+=$3; lw+=$9} /load/ {l=$3} END {printf "npm %.2f s, main thread waited %.2f s, libuv threads on cpu %.2f s and waited %.2f s, load %s", t, w, c, lw, l}')"
  done
done
