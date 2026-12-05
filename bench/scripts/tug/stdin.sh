#!/bin/zsh
# Usage: ./stdin.sh   The end of piped input must reach the container: run -i, exec -i, build -,
# and attach. Each command must finish on its own; a timeout of 30 s marks a hang.
source ${0:A:h}/tug.sh
step() {
  print -r -- "\$ $1"
  zsh -c "$1" & local job=$!
  ( sleep 30; kill $job 2>/dev/null && print "timed out" ) & local watchdog=$!
  wait $job; print "exit $?"
  kill $watchdog 2>/dev/null
}
mkdir -p $tug_root/bench/tmp/stdin && cd $tug_root/bench/tmp/stdin
step 'echo hi | docker run --rm -i alpine cat'
step 'head -c 67108864 /dev/urandom > random; shasum -a 256 < random; docker run --rm -i alpine sha256sum < random'
docker run -d --name tugbench-stdin alpine sleep 120 >/dev/null
step 'printf "a\nb\nc\n" | docker exec -i tugbench-stdin wc -l'
step 'printf "FROM alpine\nRUN echo built > /f\nCMD cat /f\n" | docker build -q -t tugbench-stdin-build - && docker run --rm tugbench-stdin-build'
step 'echo "FROM alpine" > Dockerfile; tar c Dockerfile | docker build -q -t tugbench-stdin-tar -'
docker run -d -i --name tugbench-attach alpine cat >/dev/null
step '(echo one; sleep 1; echo two) | docker attach tugbench-attach'
docker rm -f tugbench-stdin tugbench-attach >/dev/null
docker rmi tugbench-stdin-build tugbench-stdin-tar >/dev/null
