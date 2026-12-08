#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-perf] ./port_abort.sh [bytes]   Reproduces relays that never end: 50 clients
# each send 1 MiB to an echo server on a published port and reset the connection, three times. Prints the
# client sockets tugd still holds two seconds after each round; none is the right answer. Port 57340.
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-tug-perf}
tugd=$(cat ${TUG_HOME:-$HOME/.tug-perf}/started.pid)
held() { lsof -a -nP -p $tugd -iTCP:57340 2>/dev/null | grep -c -v 'COMMAND\|LISTEN' }
server='
import socket, threading
def echo(c):
    parts = []
    while True:
        data = c.recv(1 << 20)
        if not data: break
        parts.append(data)
    c.sendall(b"".join(parts)); c.close()
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", 5000)); s.listen(512)
while True: threading.Thread(target=echo, args=(s.accept()[0],)).start()
'
docker rm -f tugbench-ports >/dev/null 2>&1
docker run -d --name tugbench-ports -p 57340:5000 node:24 python3 -c "$server" >/dev/null
until python3 -c 'import socket; socket.create_connection(("127.0.0.1", 57340))' 2>/dev/null; do sleep 0.2; done
for round in 1 2 3; do
  python3 -c '
import socket, struct, sys
for _ in range(50):
    s = socket.create_connection(("127.0.0.1", 57340)); s.sendall(b"x" * int(sys.argv[1]))
    s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()' ${1:-1048576}
  sleep 2
  echo "round $round: tugd still holds $(held) client sockets"
done
docker rm -f tugbench-ports >/dev/null
