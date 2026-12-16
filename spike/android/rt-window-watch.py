#!/usr/bin/env python3
# Polls `tug app windows --json` every 0.1 s and prints a line, with the time, whenever the sessions or their windows
# change: one entry per session, its id, name and window titles. Runs until killed.
import json, subprocess, sys, time
tug = sys.argv[1]
last = None
while True:
    try:
        sessions = json.loads(subprocess.run([tug, "app", "windows", "--json"], capture_output=True, text=True, timeout=10).stdout)
        now = " ".join(f"{s['id']}[{','.join(w['title'] or '-' for w in s['windows'])}]" for s in sorted(sessions, key=lambda s: int(s["id"][1:])))
        now += f" total={sum(len(s['windows']) for s in sessions)}"
    except Exception as error:
        now = f"error {error}"
    if now != last:
        print(f"{time.time():.2f} {time.strftime('%H:%M:%S')} {now}", flush=True)
        last = now
    time.sleep(0.1)
