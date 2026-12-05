#!/bin/zsh
# Usage: [DOCKER_CONTEXT=orbstack] ./bind_bench.sh [label] [runs]   npm ci (one warm-up, then runs), find and
# tar on the large set, bind mount. Seeds the tugbench-npmcache volume from ~/.npm the first time.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
source ${0:A:h:h}/lib.sh
label=${1:-run}; runs=${2:-3}
proj=${0:A:h:h:h}/tmp/proj-large
img=node:24
npmflags=(--prefer-offline --no-audit --no-fund --loglevel=error)
timed='s=$(date +%s.%N); "$@" >/dev/null 2>&1; rc=$?; e=$(date +%s.%N); echo "$(awk "BEGIN{print $e - $s}") rc=$rc"'
crun() { docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm "$@"; }

if ! docker volume inspect tugbench-npmcache >/dev/null 2>&1; then
  docker pull -q $img >/dev/null
  docker volume create tugbench-npmcache >/dev/null
  docker run --rm -v $HOME/.npm/_cacache:/seed:ro -v tugbench-npmcache:/cache alpine cp -a /seed /cache/_cacache
  crun -v $proj:/src:ro $img sh -c "mkdir /w && cp /src/package*.json /w/ && cd /w && npm ci $npmflags >/dev/null"
fi

out=()
for i in $(seq 0 $runs); do
  rm -rf $proj/node_modules
  line=$(crun -v $proj:/app -w /app $img sh -c "$timed" _ npm ci $npmflags)
  (( i > 0 )) && out+=("npm ${line%% *}") && echo "$label npm $line"
done
for i in $(seq 1 $runs); do
  line=$(crun -v $proj:/app -w /app $img sh -c "$timed" _ sh -c 'find . -type f | wc -l'); out+=("find ${line%% *}"); echo "$label find $line"
  line=$(crun -v $proj:/app -w /app $img sh -c "$timed" _ sh -c 'tar cf - node_modules | wc -c'); out+=("tar ${line%% *}"); echo "$label tar $line"
done
for kind in npm find tar; do
  echo "$label $kind $(printf '%s\n' $out | awk -v k=$kind '$1==k {print $2}' | stats)"
done
