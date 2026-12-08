#!/bin/zsh
# Usage: [DOCKER_CONTEXT=orbstack] ./run.sh   The fsprobe checks on a bind mount under bench/tmp: is a file
# on the Mac when close() returns in the container, per step latency with 1 and 4 threads, inode
# numbers and link counts on both sides, and what link() into node_modules makes on the Mac.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug-perf}
tmp=${0:A:h:h:h:h}/tmp; probe=$tmp/probe; work=$tmp/probe-work-$DOCKER_CONTEXT
rm -rf $work; mkdir -p $work/vis $work/burst $work/lat $work/node_modules
run() { docker run --rm --name tugbench-fsprobe -v $probe:/probe:ro -v $work:/work "$@"; }
echo "== $DOCKER_CONTEXT, load $(sysctl -n vm.loadavg)"
${0:A:h}/listen.py $work/vis 47811 & sleep 0.3
run alpine /probe/fsprobe visible /work/vis 2000 host.docker.internal:47811; wait
${0:A:h}/listen.py $work/burst 47811 & sleep 0.3
run alpine /probe/fsprobe burst /work/burst 5000 host.docker.internal:47811; wait
run alpine /probe/fsprobe latency /work/lat 4000 1
run alpine /probe/fsprobe latency /work/lat 4000 4
run alpine sh -c 'cd /work; echo hello > a; ln a b; ln a node_modules/c; mkdir -p x/node_modules; ln a x/node_modules/d; stat -c "container %n inode %i links %h" a b node_modules/c x/node_modules/d; echo more >> a; cat node_modules/c | wc -c'
(cd $work; stat -f "mac       %N inode %i links %l size %z blocks %b" a b node_modules/c x/node_modules/d)
rm -rf $work
