#!/bin/bash
# Mac and container changes in one watched bind mount, then the guest kernel log and taint.
# usage: watch_stress.sh [seconds]
set -u
export DOCKER_CONTEXT=tug
seconds=${1:-60}
dir=/Users/kratos/hehe/tug/build/scratch/watch-stress
rm -rf "$dir"; mkdir -p "$dir"
for i in $(seq 1 50); do echo old > "$dir/f$i"; done
docker rm -f tugtest-watcher tugtest-writer >/dev/null 2>&1
docker run -d --name tugtest-watcher -v "$dir":/w alpine sh -c \
  'apk add -q inotify-tools >/dev/null; (inotifywait -m -r -q /w > /tmp/events &); sleep 2; echo 1 > /tmp/ready; sleep infinity' >/dev/null
until docker exec tugtest-watcher test -s /tmp/ready 2>/dev/null; do sleep 0.5; done

# An append to a file the guest never looked up must not look like a new file.
echo appended >> "$dir/f1"; sleep 1
first=$(docker exec tugtest-watcher grep ' f1$' /tmp/events | tr '\n' ';')
echo "append to an untouched file: $first"

docker run -d --name tugtest-writer -v "$dir":/w alpine sh -c \
  'i=0; while true; do i=$((i+1)); echo $i > /w/c$((i%40)); mv /w/c$((i%40)) /w/d$((i%40)); rm -f /w/d$(((i+7)%40)); mkdir -p /w/sub$((i%5)); echo x >> /w/sub$((i%5))/g; done' >/dev/null
end=$((SECONDS + seconds)); n=0
while [ $SECONDS -lt $end ]; do
  n=$((n+1)); k=$((n % 50 + 1))
  echo $n >> "$dir/f$k"
  echo $n > "$dir/tmp$k"; mv "$dir/tmp$k" "$dir/f$k"
  rm -f "$dir/f$(( (n+13) % 50 + 1 ))"; echo new > "$dir/f$(( (n+13) % 50 + 1 ))"
  mkdir -p "$dir/m$((n%7))"; mv "$dir/m$((n%7))" "$dir/n$((n%7))" 2>/dev/null; rm -rf "$dir/n$((n%7))"
done
docker rm -f tugtest-writer >/dev/null
echo "mac rounds: $n, events seen: $(docker exec tugtest-watcher wc -l /tmp/events | cut -d" " -f1)"
docker rm -f tugtest-watcher >/dev/null
docker run --rm --privileged alpine sh -c 'echo "kernel tainted: $(cat /proc/sys/kernel/tainted)"; echo "WARNING lines: $(dmesg | grep -c WARNING)"'
rm -rf "$dir"
