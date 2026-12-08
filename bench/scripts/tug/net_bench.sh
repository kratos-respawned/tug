#!/bin/zsh
# Usage: [DOCKER_CONTEXT=orbstack] ./net_bench.sh [runs] [GiB] [direct]   TCP throughput between the Mac and a
# container, both ways, 1 and 4 streams, through a published port on 127.0.0.1. The first line of a run is
# bench/baseline.md's method (a Python client into busybox nc); the rest use a Python sink and source in
# the container, which take several streams. "direct" also uses the VM's own address, which only a shell
# may reach on Tug. Ports 57321 to 57323.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug-perf}
runs=${1:-3}; gib=${2:-4}; direct=$3
client='
import socket, sys, threading, time
host, port, mib, streams, way = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
def one():
    s = socket.create_connection((host, port)); b = bytes(1 << 20)
    if way == "up":
        for _ in range(mib // streams): s.sendall(b)
        s.shutdown(socket.SHUT_WR); s.settimeout(10)
        try: s.recv(1)
        except OSError: pass
    else:
        s.sendall(b"%d\n" % (mib // streams)); got = 0; view = bytearray(1 << 20)
        while got < (mib // streams) << 20:
            n = s.recv_into(view)
            if not n: break
            got += n
    s.close()
t = time.perf_counter(); threads = [threading.Thread(target=one) for _ in range(streams)]
[x.start() for x in threads]; [x.join() for x in threads]
dt = time.perf_counter() - t
print("%s %d stream%s: %.2f s, %.2f Gbit/s" % ("Mac to container" if way == "up" else "container to Mac", streams, "" if streams == 1 else "s", dt, mib * 8 / 1024 / dt))
'
source='
import socket, threading
def listen(port, serve):
    srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); srv.bind(("0.0.0.0", port)); srv.listen(16)
    while True: threading.Thread(target=serve, args=(srv.accept()[0],)).start()
def send(c):
    mib = int(c.makefile().readline()); b = bytes(1 << 20)
    for _ in range(mib): c.sendall(b)
    c.close()
def take(c):
    view = bytearray(1 << 20)
    while c.recv_into(view): pass
    c.close()
threading.Thread(target=listen, args=(5202, send)).start()
listen(5203, take)
'
docker rm -f tugbench-sink tugbench-source tugbench-hostnet >/dev/null 2>&1
docker run -d --name tugbench-source -p 127.0.0.1:57322:5202 -p 127.0.0.1:57323:5203 node:24 python3 -c "$source" >/dev/null
echo "== $DOCKER_CONTEXT, $gib GiB, load $(sysctl -n vm.loadavg)"
for i in $(seq $runs); do
  docker run -d --name tugbench-sink -p 127.0.0.1:57321:5201 alpine sh -c 'nc -l -p 5201 > /dev/null' >/dev/null
  sleep 1
  echo -n "into nc, "; python3 -c "$client" 127.0.0.1 57321 $(( gib * 1024 )) 1 up
  docker rm -f tugbench-sink >/dev/null
  for streams in 1 4; do
    python3 -c "$client" 127.0.0.1 57323 $(( gib * 1024 )) $streams up
    python3 -c "$client" 127.0.0.1 57322 $(( gib * 1024 )) $streams down
  done
done
docker rm -f tugbench-source >/dev/null
if [[ -n $direct ]]; then
  vm=$(docker run --rm --network host alpine sh -c "ip -4 -o addr show eth0 | awk '{print \$4}' | cut -d/ -f1")
  docker run -d --name tugbench-hostnet --network host node:24 python3 -c "$source" >/dev/null
  for i in $(seq $runs); do
    echo -n "to the VM address $vm, "; python3 -c "$client" $vm 5203 $(( gib * 1024 )) 1 up
    echo -n "from the VM address, "; python3 -c "$client" $vm 5202 $(( gib * 1024 )) 1 down
  done
  docker rm -f tugbench-hostnet >/dev/null
fi
