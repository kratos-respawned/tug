#!/bin/zsh
# Usage: [DOCKER_CONTEXT=...] ./npm_threads.sh bind|volume   npm ci on the large set, then per thread of
# node: CPU seconds, seconds spent runnable but waiting for a CPU, and time slices (/proc schedstat).
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug-perf}
proj=${0:A:h:h:h}/tmp/proj-large
rm -rf $proj/node_modules
script='
[ "$1" = volume ] && { mkdir /w && cp /app/package*.json /w/ && cd /w; }
s=$(date +%s.%N)
npm ci --prefer-offline --no-audit --no-fund --loglevel=error >/dev/null 2>&1 &
pid=$!
while [ -d /proc/$pid ]; do
  snap=$(for t in /proc/$pid/task/*; do echo "$(cat $t/comm 2>/dev/null) $(cat $t/schedstat 2>/dev/null)"; done)
  [ -n "$snap" ] && last=$snap
  sleep 0.05
done
e=$(date +%s.%N)
echo "$1 npm ci $(awk "BEGIN{print $e - $s}") s"
echo "$last" | awk "NF>=4 {printf \"  %-16s cpu %6.2f s  waiting for a cpu %6.2f s  slices %d\n\", \$1, \$(NF-2)/1e9, \$(NF-1)/1e9, \$NF; c+=\$(NF-2); w+=\$(NF-1)} END {printf \"  all threads      cpu %6.2f s  waiting for a cpu %6.2f s\n\", c/1e9, w/1e9}"
'
docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm -v $proj:/app -w /app node:24 sh -c "$script" _ $1
echo "  load $(sysctl -n vm.loadavg)"
