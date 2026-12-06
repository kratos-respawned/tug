#!/usr/bin/env python3
# Usage: listen.py <dir on the Mac> <port>   The Mac side of "fsprobe visible" and "fsprobe burst": says
# whether a file the container closed is on the Mac, complete, when the container's message arrives.
import os, socket, sys, threading, time

folder, port = sys.argv[1], int(sys.argv[2])
server = socket.socket(); server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("0.0.0.0", port)); server.listen(1)
conn, _ = server.accept(); conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
appeared = {}; watching = None

def poll():
    while True:
        name = watching
        if name and name not in appeared:
            try:
                if os.stat(os.path.join(folder, name)).st_size == 4096: appeared[name] = time.perf_counter()
            except FileNotFoundError: pass
        elif not name: time.sleep(0.0001)

threading.Thread(target=poll, daemon=True).start()
late = []; seen = 0; margins = []; held = []; mtimes = []
for line in conn.makefile():
    kind, arg, *rest = line.split()
    if kind == "before":
        watching = arg
    elif kind == "closed":
        now = time.perf_counter(); seen += 1
        try: complete = os.stat(os.path.join(folder, arg)).st_size == 4096
        except FileNotFoundError: complete = False
        if not complete: late.append(arg)
        elif arg in appeared: margins.append(now - appeared[arg])
    elif kind in ("written", "appended"):
        want = 4096 if kind == "written" else 4196
        deadline = time.perf_counter() + 2; first = None; st = None
        while time.perf_counter() < deadline:
            try: st = os.stat(os.path.join(folder, arg))
            except FileNotFoundError: st = None
            if first is None: first = st.st_size if st else -1
            if st and st.st_size == want: break
            time.sleep(0.0005)
        held.append((kind, first, want, time.perf_counter() - (deadline - 2)))
        if rest and st: mtimes.append((rest[0], f"{st.st_mtime_ns // 10**9}.{st.st_mtime_ns % 10**9:09d}"))
    elif kind == "done":
        now = time.perf_counter()
        present = sum(1 for e in os.scandir(folder) if e.name.startswith("b") and e.stat().st_size == 4096)
        print(f"burst: container said done after {arg} files, {present} complete on the Mac {1e3 * (time.perf_counter() - now):.1f} ms later")
    conn.sendall(b"k")
if seen:
    margins.sort()
    print(f"visible: {seen} files, {len(late)} not complete on the Mac when the container's close() had returned")
    if margins: print(f"  complete on the Mac before the close message arrived by median {1e3 * margins[len(margins) // 2]:.3f} ms, least {1e3 * margins[0]:.3f} ms ({len(margins)} timed)")
if held:
    for kind in ("written", "appended"):
        rows = [h for h in held if h[0] == kind]
        there = sum(1 for h in rows if h[1] == h[2])
        waits = sorted(h[3] for h in rows if h[1] != h[2])
        print(f"held open, {kind}: {there} of {len(rows)} had the bytes on the Mac when the container's message arrived"
              + (f", the rest after median {1e3 * waits[len(waits) // 2]:.1f} ms, most {1e3 * waits[-1]:.1f} ms" if waits else ""))
    same = sum(1 for a, b in mtimes if a == b)
    print(f"  mtime the container saw equals the Mac's to the nanosecond: {same} of {len(mtimes)}; example container {mtimes[0][0]} mac {mtimes[0][1]}")
