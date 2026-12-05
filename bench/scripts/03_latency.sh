#!/bin/zsh
# Usage: DOCKER_CONTEXT=orbstack ./03_latency.sh [runs]
# Container start latency (docker run --rm alpine true) and Docker API latency (version, ps).
source ${0:A:h}/lib.sh
runs=${1:-10}
docker pull -q alpine:latest >/dev/null
docker run --rm --name tugbench-warm alpine true
for what in run version ps; do
  out=()
  for i in $(seq 1 $runs); do
    case $what in
      run)     line=$(timeit run docker run --rm --name tugbench-x alpine true) ;;
      version) line=$(timeit version docker version) ;;
      ps)      line=$(timeit ps docker ps) ;;
    esac
    echo "$line"
    out+=(${${(s: :)line}[2]})
  done
  echo "$what: $(printf '%s\n' $out | stats)"
done
