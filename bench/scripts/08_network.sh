#!/bin/zsh
# Usage: DOCKER_CONTEXT=orbstack ./08_network.sh [runs]
# 1) iperf3 container to container on a throwaway bridge network (host has no iperf3).
# 2) Mac -> container TCP throughput through a published port: host python socket client into a busybox nc sink.
# 3) HTTP latency to nginx on a published localhost port: 1000 sequential curls, plus ab.
source ${0:A:h}/lib.sh
runs=${1:-3}
docker network create tugbench-net >/dev/null
docker run -d --name tugbench-iperf-s --network tugbench-net alpine sh -c 'apk add -q iperf3 && iperf3 -s' >/dev/null
docker run -d --name tugbench-nginx -p 127.0.0.1:58080:80 nginx:alpine >/dev/null
sleep 6
echo "== iperf3 container->container, 10s, 1 and 4 streams"
for i in $(seq 1 $runs); do
  for P in 1 4; do
    docker run --rm --name tugbench-iperf-c --network tugbench-net alpine sh -c \
      "apk add -q iperf3 >/dev/null && iperf3 -c tugbench-iperf-s -t 10 -P $P -f g" \
      | grep -E 'receiver' | tail -1 | awk -v P=$P '{print "P=" P, $(NF-2), $(NF-1)}'
  done
done
echo "== mac->container via published port, 4 GiB through nc"
for i in $(seq 1 $runs); do
  docker run -d --name tugbench-sink -p 127.0.0.1:55201:5201 alpine sh -c 'nc -l -p 5201 > /dev/null' >/dev/null
  sleep 1
  t0=$EPOCHREALTIME
  python3 -c 'import socket; s = socket.create_connection(("127.0.0.1", 55201)); b = bytes(1 << 20); [s.sendall(b) for _ in range(4096)]; s.shutdown(socket.SHUT_WR); s.settimeout(10); s.recv(1); s.close()'
  dt=$(( EPOCHREALTIME - t0 ))
  printf "mac_to_container %.2f s  %.2f Gbit/s\n" $dt $(( 4096.0 * 8 / 1024 / dt ))
  docker rm -f tugbench-sink >/dev/null
done
echo "== http latency to nginx on 127.0.0.1:58080"
for i in $(seq 1 $runs); do
  t0=$EPOCHREALTIME
  for n in $(seq 1 1000); do curl -s -o /dev/null http://127.0.0.1:58080/; done
  dt=$(( EPOCHREALTIME - t0 ))
  printf "curl_loop_1000 total=%.2fs per_req_ms=%.3f\n" $dt $(( dt ))
done
if command -v ab >/dev/null; then
  for i in $(seq 1 $runs); do
    ab -q -n 1000 -c 1 http://127.0.0.1:58080/ 2>&1 | grep -E 'Requests per second|Time per request.*\(mean\)$' | tr -s ' ' | tr '\n' ' '; echo " (c=1)"
    ab -q -n 10000 -c 16 http://127.0.0.1:58080/ 2>&1 | grep -E 'Requests per second' | tr -s ' '; echo " (c=16)"
  done
fi
docker rm -f tugbench-iperf-s tugbench-nginx >/dev/null
docker network rm tugbench-net >/dev/null
