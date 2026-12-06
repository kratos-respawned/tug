#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-perf] ./port_checks.sh   Published ports through tugd: content both ways with a
# half close, a port nobody listens on, a client that aborts, more connections at once than there are
# links, churn, a port the VM just dialled from, UDP, the bind addresses, and no descriptors left behind. Ports 57340 to 57344.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug-perf}
tugd=$(cat ${TUG_HOME:-$HOME/.tug-perf}/started.pid)
failures=0
check() { if [[ $2 == $3 ]]; then echo "PASS $1"; else echo "FAIL $1: got '$2', expected '$3'"; failures=$(( failures + 1 )); fi }
open_sockets() { lsof -a -nP -p $tugd -iTCP -iUDP 2>/dev/null | grep -c -v COMMAND }

server='
import hashlib, socket, threading
def listen(port, serve, kind=socket.SOCK_STREAM):
    s = socket.socket(socket.AF_INET, kind); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", port))
    if kind == socket.SOCK_DGRAM:
        while True:
            data, peer = s.recvfrom(65536); s.sendto(data[::-1], peer)
    s.listen(512)
    while True: threading.Thread(target=serve, args=(s.accept()[0],)).start()
def digest_then_echo(c):
    parts = []
    while True:
        data = c.recv(1 << 20)
        if not data: break
        parts.append(data)
    body = b"".join(parts); c.sendall(hashlib.sha256(body).hexdigest().encode() + b"\n"); c.sendall(body); c.close()
def speak_first(c):
    c.sendall(b"x" * (8 << 20)); c.close()
threading.Thread(target=listen, args=(5001, speak_first)).start()
threading.Thread(target=listen, args=(5002, None, socket.SOCK_DGRAM)).start()
listen(5000, digest_then_echo)
'
docker rm -f tugbench-ports tugbench-ports-all tugbench-nginx >/dev/null 2>&1
before=$(open_sockets)
docker run -d --name tugbench-ports -p 57340:5000 -p 127.0.0.1:57341:5001 -p 57342:5002/udp -p 57343:5999 node:24 python3 -c "$server" >/dev/null
docker run -d --name tugbench-ports-all -p 0.0.0.0:57344:80 nginx:alpine >/dev/null
docker run -d --name tugbench-nginx -p 127.0.0.1:57330:80 nginx:alpine >/dev/null
until python3 -c 'import socket; s = socket.create_connection(("127.0.0.1", 57341)); assert s.recv(1)' 2>/dev/null; do sleep 0.2; done

check "content both ways with a half close, 64 MiB" "$(python3 -c '
import hashlib, os, socket
body = os.urandom(64 << 20); s = socket.create_connection(("127.0.0.1", 57340)); s.sendall(body); s.shutdown(socket.SHUT_WR)
f = s.makefile("rb"); said = f.readline().strip().decode(); back = f.read()
print(said == hashlib.sha256(body).hexdigest() and back == body)')" True

check "the container speaks first and closes, 8 MiB" "$(python3 -c '
import socket
s = socket.create_connection(("127.0.0.1", 57341)); n = 0
while True:
    data = s.recv(1 << 20)
    if not data: break
    n += len(data)
print(n)')" $(( 8 << 20 ))

check "a port nobody listens on closes at once" "$(python3 -c '
import socket, time
t = time.time(); s = socket.create_connection(("127.0.0.1", 57343)); s.settimeout(5)
try: got = s.recv(1)
except ConnectionResetError: got = b""
print(got == b"" and time.time() - t < 1)')" True

check "300 connections held open at once all answer" "$(python3 -c '
import hashlib, socket
held = [socket.create_connection(("127.0.0.1", 57340)) for _ in range(300)]
good = 0
for i, s in enumerate(held):
    body = b"%d" % i * 1000; s.sendall(body); s.shutdown(socket.SHUT_WR)
    f = s.makefile("rb"); good += f.readline().strip().decode() == hashlib.sha256(body).hexdigest() and f.read() == body
print(good)')" 300

python3 -c '
import socket, struct
for _ in range(50):
    s = socket.create_connection(("127.0.0.1", 57340)); s.sendall(b"x" * (1 << 20))
    s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()'
check "after 50 aborted clients the port still answers" "$(python3 -c '
import socket
s = socket.create_connection(("127.0.0.1", 57340)); s.sendall(b"abc"); s.shutdown(socket.SHUT_WR); print(len(s.makefile("rb").read()))')" 68

check "UDP answers" "$(python3 -c '
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(3); s.sendto(b"abc", ("127.0.0.1", 57342)); print(s.recv(100).decode())')" cba

check "churn, 20,000 requests at 64 at once, failed" "$(ab -q -n 20000 -c 64 http://127.0.0.1:57330/ 2>&1 | awk '/Failed requests/ {print $3}')" 0
check "churn, 20,000 requests at 16 at once, failed" "$(ab -q -n 20000 -c 16 http://127.0.0.1:57330/ 2>&1 | awk '/Failed requests/ {print $3}')" 0

docker rm -f tugbench-nginx >/dev/null
low=$(docker run --rm --network host alpine cut -f1 /proc/sys/net/ipv4/ip_local_port_range)
check "after the churn, 200 ports the VM itself dials from can be published" "$(docker run -d --name tugbench-nginx -p 127.0.0.1:$low-$(( low + 199 )):80 nginx:alpine 2>&1 | grep -c 'already in use')" 0

listening() { lsof -a -nP -p $tugd -iTCP:$1 -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $9}' | sort | tr '\n' ' ' }
check "a port with no address listens on loopback only" "$(listening 57340)" "[::1]:57340 127.0.0.1:57340 "
check "a port given 0.0.0.0 listens on every address" "$(listening 57344)" "*:57344 "

docker rm -f tugbench-ports tugbench-ports-all tugbench-nginx >/dev/null
sleep 3
check "tugd holds no more sockets than before" "$(open_sockets)" $before
echo "$failures failures"
