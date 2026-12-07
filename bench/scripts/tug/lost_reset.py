import socket, struct, sys, threading, time
# Usage: lost_reset.py DELAY CLIENTS [keepalive]   No Tug involved. A server on 127.0.0.1 reads with DELAY
# seconds between reads; each client sends 1 MiB and resets. Counts servers that see the reset, the end of
# input, or neither within 6 s. With "keepalive" the server probes after one quiet second.
delay = float(sys.argv[1]); n = int(sys.argv[2]); keep = len(sys.argv) > 3
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); srv.bind(("127.0.0.1", 0)); srv.listen(512)
port = srv.getsockname()[1]
res = {"reset": 0, "eof": 0, "hung": 0, "bytes": []}
lock = threading.Lock()
def serve(c):
    if keep:
        c.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
        c.setsockopt(socket.IPPROTO_TCP, 0x10, 1)   # TCP_KEEPALIVE idle seconds
        c.setsockopt(socket.IPPROTO_TCP, 0x101, 1)  # TCP_KEEPINTVL
        c.setsockopt(socket.IPPROTO_TCP, 0x102, 2)  # TCP_KEEPCNT
    got = 0; c.settimeout(6)
    try:
        while True:
            time.sleep(delay)
            d = c.recv(262144)
            if not d: k = "eof"; break
            got += len(d)
    except socket.timeout: k = "hung"
    except OSError: k = "reset"
    with lock: res[k] += 1; res["bytes"].append(got)
    c.close()
ts = []
def acc():
    for _ in range(n):
        t = threading.Thread(target=serve, args=(srv.accept()[0],)); t.start(); ts.append(t)
a = threading.Thread(target=acc); a.start()
for _ in range(n):
    s = socket.create_connection(("127.0.0.1", port)); s.sendall(b"x" * 1048576)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()
a.join()
for t in ts: t.join()
print("delay", delay, {k: v for k, v in res.items() if k != "bytes"}, "full", sum(1 for b in res["bytes"] if b == 1048576))
