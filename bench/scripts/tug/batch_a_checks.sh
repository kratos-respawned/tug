#!/bin/bash
# The trial findings of fix batch A, each printed as what was seen. Run with Tug installed and idle.
set -u
export DOCKER_CONTEXT=tug
tug=/Users/kratos/hehe/tug/build/tug/bin/tug
lan=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
docker rm -f tugtest-web tugtest-web0 tugtest-clock tugtest-v6a >/dev/null 2>&1
docker network rm tugtest-v6 >/dev/null 2>&1

echo "== open files (want 1048576 1048576)"
docker run --rm alpine sh -c 'echo $(ulimit -Sn) $(ulimit -Hn)'

echo "== sysctls and disks"
docker run --rm --network host alpine cat /proc/sys/net/ipv6/conf/all/forwarding | sed "s/^/VM net.ipv6.conf.all.forwarding=/"
docker run --rm alpine sh -c 'for k in vm/max_map_count vm/overcommit_memory fs/inotify/max_user_instances fs/inotify/max_user_watches; do echo "$k=$(cat /proc/sys/$k)"; done; for q in /sys/block/vd*/queue; do echo "$q rotational=$(cat $q/rotational) read_ahead_kb=$(cat $q/read_ahead_kb)"; done'

echo "== swap limit warning on --memory (want none)"
docker run --rm --memory 64m alpine true 2>&1 | grep -c WARNING

echo "== IPv6 network"
if docker network create --ipv6 --subnet fd00:dead:beef::/64 tugtest-v6 >/dev/null; then
  docker run -d --name tugtest-v6a --network tugtest-v6 alpine sleep 300 >/dev/null
  address=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.GlobalIPv6Address}}{{end}}' tugtest-v6a)
  docker run --rm --network tugtest-v6 alpine sh -c "ping -6 -c 2 -W 2 $address >/dev/null && echo 'container to container over IPv6: ok' || echo 'container to container over IPv6: FAIL'"
  docker run --rm --network tugtest-v6 alpine sh -c "ping -6 -c 2 -W 3 2001:4860:4860::8888 >/dev/null && echo 'IPv6 egress: ok' || echo 'IPv6 egress: none'"
  docker rm -f tugtest-v6a >/dev/null; docker network rm tugtest-v6 >/dev/null
fi

echo "== ports"
docker run -d --name tugtest-web -p 18213:80 python:3.12-slim python3 -m http.server 80 >/dev/null
docker run -d --name tugtest-web0 -p 0.0.0.0:18214:80 python:3.12-slim python3 -m http.server 80 >/dev/null
sleep 3
probe() { curl -s -o /dev/null -m 2 -w '%{http_code}' "$1" | grep -q 200 && echo "$2: answers" || echo "$2: no answer"; }
probe http://127.0.0.1:18213/ "-p 18213:80 at Mac 127.0.0.1"
probe "http://[::1]:18213/" "-p 18213:80 at Mac ::1"
probe "http://$lan:18213/" "-p 18213:80 at Mac LAN $lan"
probe "http://$lan:18214/" "-p 0.0.0.0:18214:80 at Mac LAN $lan"
docker run --rm alpine sh -c 'wget -q -T 2 -O /dev/null http://172.17.0.1:18213/ && echo "-p 18213:80 from a container at 172.17.0.1: answers" || echo "-p 18213:80 from a container at 172.17.0.1: no answer"'
docker port tugtest-web
docker rm -f tugtest-web tugtest-web0 >/dev/null

echo "== host.docker.internal"
python3 -m http.server 18998 --bind 127.0.0.1 >/dev/null 2>&1 & loopback=$!
python3 -m http.server 18999 --bind 0.0.0.0 >/dev/null 2>&1 & everywhere=$!
sleep 1
docker run --rm alpine sh -c 'getent hosts host.docker.internal gateway.docker.internal; for p in 18998 18999; do wget -q -T 2 -O /dev/null http://host.docker.internal:$p/ && echo "Mac server on port $p: answers" || echo "Mac server on port $p: no answer"; done'
kill $loopback $everywhere

echo "== clock of a container without a label"
docker run -d --name tugtest-clock alpine sleep 300 >/dev/null
$tug clock tugtest-clock -30d
docker exec tugtest-clock date -u
$tug clock tugtest-clock reset
docker exec tugtest-clock date -u
docker rm -f tugtest-clock >/dev/null
