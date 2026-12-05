#!/bin/zsh
# Usage: ./clock_tests.sh   Phase 2 per container clock checks against a running Tug VM on the patched kernel.
# Needs bench/tmp/clock/ from clock/build.sh. Creates only tugbench-* containers and removes them.
source ${0:A:h}/tug.sh
here=${0:A:h}
bin=${here:h:h}/tmp/clock
tools=(-v $bin:/t:ro)
past=-30d
title() { print; print -r -- "== $*" }
vm_now() { docker run --rm $tools alpine /t/clocktest now }

title "1. date and language runtimes: unlabelled, then tug.clock=$past, then tug.clock=+365d, then 2026-01-01T09:00:00"
for label in "" "--label tug.clock=$past" "--label tug.clock=+365d" "--label tug.clock=2026-01-01T09:00:00"; do
  print -r -- "-- ${label:-no label}  (VM clock $(date -u -r ${$(vm_now)%.*} +%FT%TZ))"
  flags=(${=label})
  print -r -- "alpine date:   $(docker run --rm $flags alpine date -u +%FT%TZ)"
  print -r -- "debian date:   $(docker run --rm $flags debian:stable-slim date -u +%FT%TZ)"
  print -r -- "static Go:     $(docker run --rm $flags $tools alpine /t/now-go)"
  print -r -- "node:          $(docker run --rm $flags node:24 node -e 'console.log(new Date().toISOString())')"
  print -r -- "python:        $(docker run --rm $flags python:3.13-alpine python3 -c 'import datetime; print(datetime.datetime.now(datetime.timezone.utc))')"
  print -r -- "java:          $(docker run --rm $flags eclipse-temurin:21-jdk-alpine sh -c \
    'echo "class T { public static void main(String[] a) { System.out.println(java.time.Instant.now()); } }" > /tmp/T.java && java /tmp/T.java')"
done

title "2. postgres:16.4 select now(), unlabelled and tug.clock=$past"
for label in "" "--label tug.clock=$past"; do
  docker run -d --name tugbench-pgclock ${=label} -e POSTGRES_PASSWORD=x postgres:16.4 >/dev/null
  until docker exec tugbench-pgclock pg_isready -q 2>/dev/null; do sleep 0.2; done
  sleep 1
  print -r -- "${label:-no label}: $(docker exec tugbench-pgclock psql -U postgres -Atc 'select now()')"
  docker rm -f tugbench-pgclock >/dev/null
done

title "3. shifted clock runs at normal speed: realtime and monotonic, 5 s apart, tug.clock=$past"
docker run --rm --label tug.clock=$past $tools alpine sh -c \
  'a=$(/t/clocktest now); m=$(cut -d" " -f1 /proc/uptime); sleep 5; b=$(/t/clocktest now); n=$(cut -d" " -f1 /proc/uptime);
   echo "realtime $a -> $b, difference $(awk "BEGIN{print $b - $a}") s; uptime difference $(awk "BEGIN{print $n - $m}") s"'

title "4. timers in a shifted container: sleep 2 and absolute realtime deadlines 1 s ahead"
for label in "+0s" "$past" "+365d"; do
  print -r -- "-- tug.clock=$label"
  docker run --rm --label tug.clock=$label $tools alpine sh -c \
    't0=$(cut -d" " -f1 /proc/uptime); sleep 2; t1=$(cut -d" " -f1 /proc/uptime); echo "sleep 2                      $(awk "BEGIN{print $t1 - $t0}") s"; /t/clocktest timers'
done

title "5. docker exec into a shifted container"
docker run -d --name tugbench-exec --label tug.clock=$past alpine sleep 300 >/dev/null
print -r -- "VM:   $(date -u -r ${$(vm_now)%.*} +%FT%TZ)"
print -r -- "exec: $(docker exec tugbench-exec date -u +%FT%TZ)"

title "6. change the clock of a running container: a loop that prints date every second, moved from $past to +365d"
docker run -d --name tugbench-live --label tug.clock=$past alpine sh -c 'while true; do date -u +%FT%TZ; sleep 1; done' >/dev/null
sleep 2.5
$tug clock tugbench-live +365d
sleep 2.5
docker logs tugbench-live
print -r -- "new exec: $(docker exec tugbench-live date -u +%FT%TZ)"
print -r -- "-- an exec session that is already running while tugbench-exec moves to 2026-01-01T09:00:00"
docker exec -d tugbench-exec sh -c 'while true; do date -u +%FT%TZ >> /tmp/exec.log; sleep 1; done'
sleep 2.5
$tug clock tugbench-exec 2026-01-01T09:00:00
sleep 2.5
docker exec tugbench-exec cat /tmp/exec.log
docker rm -f tugbench-live tugbench-exec >/dev/null

title "7. compose project: two services on tug.clock=$past, agreement and a token check, then one step change"
project=${here:h:h}/tmp/clockproject
mkdir -p $project
cat > $project/compose.yaml <<EOF
name: tugbench-clock
services:
  issuer:
    image: alpine
    command: sleep 600
    labels: { tug.clock: "$past" }
    volumes: [ "$bin:/t:ro" ]
  verifier:
    image: alpine
    command: sleep 600
    labels: { tug.clock: "$past" }
    volumes: [ "$bin:/t:ro" ]
EOF
docker compose -f $project/compose.yaml up -d --quiet-pull 2>/dev/null
token_check() {
  local issued=$(docker compose -f $project/compose.yaml exec -T issuer /t/clocktest now)
  docker compose -f $project/compose.yaml exec -T verifier sh -c \
    "now=\$(/t/clocktest now); awk -v i=$issued -v n=\$now 'BEGIN{ ok = (n >= i - 1 && n < i + 5); printf \"issued %.3f, expires %.3f, verifier now %.3f: %s\n\", i, i + 5, n, ok ? \"valid\" : \"REJECTED\" }'"
}
compare() {
  docker run --rm --privileged --pid=host $tools alpine /t/clocktest compare \
    $(docker inspect -f '{{.State.Pid}}' tugbench-clock-issuer-1 tugbench-clock-verifier-1)
}
print -r -- "issuer:   $(docker compose -f $project/compose.yaml exec -T issuer date -u +%FT%TZ)"
print -r -- "verifier: $(docker compose -f $project/compose.yaml exec -T verifier date -u +%FT%TZ)"
for i in 1 2 3; do compare; done
token_check
print -r -- "-- tug clock --project tugbench-clock +365d"
$tug clock --project tugbench-clock +365d
for i in 1 2 3; do compare; done
token_check
print -r -- "issuer:   $(docker compose -f $project/compose.yaml exec -T issuer date -u +%FT%TZ)"
docker compose -f $project/compose.yaml down -t 0 2>/dev/null

title "8. clock_settime inside a shifted container, with CAP_SYS_TIME"
docker run --rm --label tug.clock=$past --cap-add SYS_TIME $tools alpine /t/clocktest settime

title "9. what does not follow the shifted clock (tug.clock=$past)"
docker run --rm --label tug.clock=$past alpine sh -c \
  'touch /tmp/f; echo "date:          $(date -u +%FT%TZ)"; echo "new file mtime: $(date -u -r /tmp/f +%FT%TZ)";
   echo "btime in /proc/stat: $(date -u -d @$(awk "/^btime/{print \$2}" /proc/stat) +%FT%TZ)"'
