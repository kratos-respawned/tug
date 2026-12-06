#!/bin/zsh
# Usage: ./run.sh shell|agent   Runs probe.c against the perf VM (192.168.233.2) from this shell, or as a
# throwaway launchd agent (work.extrude.tug.perf-lnp), which is what local network privacy applies to.
export DOCKER_CONTEXT=tug-perf
root=${0:A:h:h:h:h:h}; tmp=$root/bench/tmp
gateway=192.168.233.1; vm=192.168.233.2; port=57400; label=work.extrude.tug.perf-lnp
cc -O2 -o $tmp/lnp-probe ${0:A:h}/probe.c
log=$tmp/lnp-$1.txt; rm -f $log
guest='
import socket, time, threading
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); srv.bind(("0.0.0.0", PORT)); srv.listen(8)
threading.Thread(target=lambda: [srv.accept()[0].close() for _ in range(8)], daemon=True).start()
for port in (PORT + 1, PORT + 2):
    deadline = time.time() + 45
    while time.time() < deadline:
        try:
            s = socket.create_connection(("GATEWAY", port), timeout=2); break
        except OSError: time.sleep(0.2)
    else:
        print("the VM could not connect to port", port); continue
    s.settimeout(30); b = bytes(1 << 20)
    try:
        for _ in range(2048): s.sendall(b)
        s.shutdown(socket.SHUT_WR); got = 0; view = bytearray(1 << 20)
        while True:
            n = s.recv_into(view)
            if not n: break
            got += n
        s.sendall(b"k"); print("the VM sent 2 GiB to port", port, "and got back", got, "bytes")
    except OSError as e: print("the VM failed sending to port", port, e)
    s.close()
'
docker rm -f tugbench-lnp >/dev/null 2>&1
docker run -d --name tugbench-lnp --network host node:24 python3 -c "${${guest//PORT/$port}//GATEWAY/$gateway}" >/dev/null
sleep 1
if [[ $1 == shell ]]; then
  $tmp/lnp-probe $log $gateway $vm $port
else
  plist=$tmp/$label.plist
  cat > $plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array><string>$tmp/lnp-probe</string><string>$log</string><string>$gateway</string><string>$vm</string><string>$port</string></array>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl bootstrap gui/$(id -u) $plist
  for i in $(seq 100); do grep -q '== done' $log 2>/dev/null && break; sleep 1; done
  launchctl bootout gui/$(id -u)/$label
  rm -f $plist
fi
cat $log
docker logs tugbench-lnp 2>&1 | tail -3
docker rm -f tugbench-lnp >/dev/null
