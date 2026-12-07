#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-perf2] ./mixed_soak.sh [seconds]   npm ci on a bind mount in a loop while clients
# send 8 MiB through a published port and read it back, and ten more abort in the middle, for ten minutes
# by default. A hang shows as a step over its limit (npm ci 120 s, a transfer 30 s) or as client sockets
# tugd still holds at the end. Port 57345.
home=${TUG_HOME:-$HOME/.tug}
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-${${home:t}#.}}
seconds=${1:-600}
tugd=$(cat $home/started.pid 2>/dev/null || cat $home/tugd.pid)
proj=${0:A:h:h:h}/tmp/proj-large
zmodload zsh/datetime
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
docker rm -f tugbench-soak tugbench-npm >/dev/null 2>&1
docker run -d --name tugbench-soak -p 57345:5000 node:24 python3 -c "$server" >/dev/null
until python3 -c 'import socket; socket.create_connection(("127.0.0.1", 57345))' 2>/dev/null; do sleep 0.2; done
deadline=$(( EPOCHSECONDS + seconds ))
results=$(mktemp -d)

{
  runs=0; slowest=0
  while (( EPOCHSECONDS < deadline )); do
    rm -rf $proj/node_modules
    t0=$EPOCHREALTIME
    docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm -v $proj:/app -w /app node:24 \
      timeout 120 npm ci --prefer-offline --no-audit --no-fund --loglevel=error >/dev/null 2>&1 || { echo "npm ci failed or hung" >> $results/failures; break }
    took=$(( EPOCHREALTIME - t0 )); (( took > slowest )) && slowest=$took; (( runs++ ))
  done
  echo "npm ci: $runs runs, slowest $(printf %.1f $slowest) s" > $results/npm
} &
python3 - $deadline > $results/ports <<'PY' &
import hashlib, os, socket, struct, sys, time
deadline = float(sys.argv[1]); transfers = aborts = 0; slowest = 0.0
while time.time() < deadline:
    data = os.urandom(8 << 20); started = time.time()
    s = socket.create_connection(("127.0.0.1", 57345)); s.settimeout(30)
    s.sendall(data); s.shutdown(socket.SHUT_WR)
    back = hashlib.sha256()
    while chunk := s.recv(1 << 20): back.update(chunk)
    s.close()
    if back.digest() != hashlib.sha256(data).digest(): print("a transfer came back different"); sys.exit(1)
    transfers += 1; slowest = max(slowest, time.time() - started)
    for _ in range(10):
        s = socket.create_connection(("127.0.0.1", 57345)); s.sendall(b"x" * (1 << 20))
        s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close(); aborts += 1
print(f"port: {transfers} transfers of 8 MiB read back intact, slowest {slowest:.1f} s, {aborts} aborted clients")
PY
wait
cat $results/npm $results/ports
[[ -e $results/failures ]] && cat $results/failures
sleep 3
echo "tugd still holds $(lsof -a -nP -p $tugd -iTCP:57345 2>/dev/null | grep -c -v 'COMMAND\|LISTEN') client sockets"
docker rm -f tugbench-soak >/dev/null
rm -rf $results
