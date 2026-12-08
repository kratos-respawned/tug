#!/bin/zsh
# Usage: ./clock_any.sh   Every container on its own clock: cost, what the default leaves alone, the
# cases that share a namespace, Docker-in-Docker, and moving the trial stack. Needs bench/tmp/clock from
# clock/build.sh and the trial stack running.
source ${0:A:h}/tug.sh
bin=${0:A:h:h:h}/tmp/clock
tools=(-v $bin:/t:ro)
title() { print; print -r -- "== $*" }
docker rm -f tugtest-a tugtest-b tugtest-dind >/dev/null 2>&1

title "clock_gettime(CLOCK_REALTIME) cost, 10 million calls, ns per call"
for label in "" "--label tug.clock=-30d" "--label tug.clock=none"; do
  print -r -- "${label:-no label}: $(for i in 1 2 3; do docker run --rm ${=label} $tools alpine /t/clocktest loop 10000000; done | tr '\n' ' ')"
done

title "monotonic, boottime and uptime: a default container against the VM's namespace"
script='import time; print(round(time.clock_gettime(time.CLOCK_MONOTONIC), 2), round(time.clock_gettime(time.CLOCK_BOOTTIME), 2), open("/proc/uptime").read().split()[0])'
docker run -d --name tugtest-a python:3.12-slim sleep 120 >/dev/null
docker run -d --name tugtest-b --pid=host python:3.12-slim sleep 120 >/dev/null
print -r -- "default container  monotonic boottime uptime: $(docker exec tugtest-a python3 -c $script)"
print -r -- "VM namespace       monotonic boottime uptime: $(docker exec tugtest-b python3 -c $script)"
print -r -- "time namespace of the default container differs from the VM's: $(docker exec tugtest-a readlink /proc/self/ns/time) vs $(docker exec --privileged tugtest-b readlink /proc/1/ns/time)"
print -r -- "uptime in the default container: $(docker exec tugtest-a cat /proc/uptime)"
docker rm -f tugtest-b >/dev/null

title "cases that share a namespace"
docker run -d --name tugtest-b --pid=container:tugtest-a alpine sleep 120 >/dev/null && print -r -- "--pid=container: started"
print -r -- "same time namespace as tugtest-a: $(docker exec tugtest-a readlink /proc/self/ns/time) $(docker exec tugtest-b readlink /proc/self/ns/time)"
$tug clock tugtest-a -30d
print -r -- "tugtest-b after moving tugtest-a: $(docker exec tugtest-b date -u +%FT%TZ)"
docker rm -f tugtest-b >/dev/null
docker run --rm --pid=host alpine date -u +%FT%TZ | sed 's/^/--pid=host starts, VM time: /'
docker run --rm --privileged alpine date -u +%FT%TZ | sed 's/^/--privileged starts: /'
docker run -d --name tugtest-b --label tug.clock=none alpine sleep 120 >/dev/null
$tug clock tugtest-b +1d
docker rm -f tugtest-a tugtest-b >/dev/null

title "Docker-in-Docker"
docker run -d --name tugtest-dind --privileged -e DOCKER_TLS_CERTDIR= docker:dind >/dev/null
until docker exec tugtest-dind docker info >/dev/null 2>&1; do sleep 1; done
print -r -- "inner container: $(docker exec tugtest-dind docker run --rm busybox date -u +%FT%TZ 2>/dev/null | tail -1)"
$tug clock tugtest-dind -30d
print -r -- "inner container after moving the outer one: $(docker exec tugtest-dind docker run --rm busybox date -u +%FT%TZ 2>/dev/null | tail -1)"
docker rm -f tugtest-dind >/dev/null

title "the trial stack, unmodified compose file"
for when in -30d +60d reset; do
  $tug clock --project core_dev_setup $when
  print -r -- "core_pg_db now(): $(docker exec -e PGPASSWORD=postgres core_pg_db psql -U postgres -Atc 'select now()')"
done
