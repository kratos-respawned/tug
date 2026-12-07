import hashlib, os, socket, struct, sys, time
# Usage: stall_probe.py SECONDS ABORTS   Needs the echo container of mixed_soak.sh on port 57345. Sends 8 MiB,
# reads it back, then ABORTS clients send 1 MiB and reset; prints every transfer over 1 s with the time of
# each phase and every pause over 0.5 s in the bytes coming back, and every round of aborted clients over 1 s.
deadline = time.time() + float(sys.argv[1]); aborts_per = int(sys.argv[2]); n = 0; slow = 0
while time.time() < deadline:
    data = os.urandom(8 << 20); t0 = time.time()
    s = socket.create_connection(("127.0.0.1", 57345)); s.settimeout(60)
    t1 = time.time(); s.sendall(data); s.shutdown(socket.SHUT_WR); t2 = time.time()
    got = 0; first = None; gaps = []
    last = time.time()
    while True:
        chunk = s.recv(1 << 20)
        now = time.time()
        if first is None: first = now
        if now - last > 0.5: gaps.append((round(now - last, 2), got))
        last = now
        if not chunk: break
        got += len(chunk)
    s.close(); t3 = time.time(); n += 1
    if t3 - t0 > 1:
        slow += 1
        print(f"{time.strftime('%H:%M:%S')} transfer {n}: connect {t1-t0:.2f} send {t2-t1:.2f} first byte back after {first-t2:.2f} total {t3-t0:.2f} got {got} gaps {gaps}", flush=True)
    t4 = time.time()
    for _ in range(aborts_per):
        a = socket.create_connection(("127.0.0.1", 57345), timeout=120); a.sendall(b"x" * (1 << 20))
        a.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); a.close()
    if time.time() - t4 > 1:
        slow += 1
        print(f"{time.strftime('%H:%M:%S')} the aborted clients after transfer {n} took {time.time()-t4:.2f}", flush=True)
print(f"{n} transfers, {slow} steps over 1 s", flush=True)
