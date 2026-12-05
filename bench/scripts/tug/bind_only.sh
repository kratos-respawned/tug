#!/bin/zsh
# Usage: ./bind_only.sh [runs] [extra docker run flags]   Bind mount half of 05_bindmount.sh on the large
# set: npm ci, find and tar on a bind mount. Needs the warm tugbench-npmcache volume that script leaves.
runs=${1:-3}; shift
proj=${0:A:h:h:h}/tmp/proj-large
img=node:24
timed='s=$(date +%s.%N); "$@" >/dev/null 2>&1; rc=$?; e=$(date +%s.%N); echo "$(awk "BEGIN{print $e - $s}") rc=$rc"'
crun() { docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm "$@"; }
for i in $(seq 1 $runs); do
  rm -rf $proj/node_modules
  echo "bind $(crun -v $proj:/app -w /app $img sh -c "$timed" _ npm ci --prefer-offline --no-audit --no-fund --loglevel=error)"
done
for i in $(seq 1 $runs); do
  echo "find_bind $(crun -v $proj:/app -w /app $img sh -c "$timed" _ sh -c 'find . -type f | wc -l')"
  echo "tar_bind $(crun -v $proj:/app -w /app $img sh -c "$timed" _ sh -c 'tar cf - node_modules | wc -c')"
done
