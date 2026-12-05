#!/bin/zsh
# Usage: ./bench.sh LABEL PLATFORM [runs]   The phase 2 CPU tests, a node CPU benchmark, npm ci on the
# large project and redis-commander start (an amd64-only image), for linux/arm64 or linux/amd64 on Tug.
# busybox date has no %N, so the alpine timings read /proc/uptime, in 0.01 s steps.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug}
zmodload zsh/datetime
here=${0:A:h}
label=$1; platform=$2; runs=${3:-3}
proj=${0:A:h:h:h:h}/tmp/proj-large
x=(docker run --rm --platform $platform)

for image in alpine node:24; do docker pull -q --platform $platform $image >/dev/null; done
echo "== $label $platform: $($x alpine uname -m)"
for i in $(seq 1 $runs); do
  echo "$label sha256_300MB $($x alpine sh -c 's=$(cut -d" " -f1 /proc/uptime); dd if=/dev/zero bs=1M count=300 2>/dev/null | sha256sum >/dev/null; e=$(cut -d" " -f1 /proc/uptime); awk "BEGIN{print $e - $s}"')"
  echo "$label shloop_1M $($x alpine sh -c 's=$(cut -d" " -f1 /proc/uptime); i=0; while [ $i -lt 1000000 ]; do i=$((i+1)); done; e=$(cut -d" " -f1 /proc/uptime); awk "BEGIN{print $e - $s}"')"
  echo "$label node_cpu $($x -v $here:/b:ro node:24 node /b/cpu.js)"
done
for i in $(seq 1 $runs); do
  rm -rf $proj/node_modules
  echo "$label npm_ci $($x -v tugbench-npmcache:/root/.npm -v $proj:/app -w /app node:24 sh -c \
    's=$(date +%s.%N); npm ci --prefer-offline --no-audit --no-fund --loglevel=error >/dev/null 2>&1; rc=$?; e=$(date +%s.%N); echo "$(awk "BEGIN{print $e - $s}") rc=$rc"')"
done
rm -rf $proj/node_modules
[[ $platform == linux/amd64 ]] && for i in $(seq 1 $runs); do
  docker rm -f tugbench-rc >/dev/null 2>&1
  s=$EPOCHREALTIME
  docker run -d --name tugbench-rc --platform $platform -p 18082:8081 rediscommander/redis-commander >/dev/null
  until curl -s -o /dev/null http://127.0.0.1:18082/; do sleep 0.05; done
  e=$EPOCHREALTIME
  code=$(curl -s -o /dev/null -w '%{http_code} %{size_download}' http://127.0.0.1:18082/)
  echo "$label redis_commander_http $(printf %.2f $(( e - s ))) http=$code arch=$(docker exec tugbench-rc uname -m)"
done
docker rm -f tugbench-rc >/dev/null 2>&1
