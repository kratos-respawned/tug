#!/usr/bin/env python3
"""Times `docker run --rm alpine true` and splits each run with docker events.

Usage: [GAP=seconds] start_split.py [runs] [extra docker run flags...]
Phases: create = CLI start to the create event, start = create to start event,
run = start to die, remove = die to destroy, exit = destroy to CLI exit.
"""
import json, os, statistics, subprocess, sys, time

runs = int(sys.argv[1]) if len(sys.argv) > 1 else 10
extra = sys.argv[2:]
subprocess.run(["docker", "run", "--rm", "--name", "tugbench-warm", *extra, "alpine", "true"], check=True)
events = subprocess.Popen(["docker", "events", "--filter", "type=container", "--format", "{{json .}}"],
                          stdout=subprocess.PIPE, text=True)
time.sleep(0.3)
rows = []
for i in range(runs):
    name = f"tugbench-split-{i}"
    t0 = time.time_ns()
    subprocess.run(["docker", "run", "--rm", "--name", name, *extra, "alpine", "true"], check=True)
    t1 = time.time_ns()
    rows.append((name, t0, t1))
    time.sleep(float(os.environ.get("GAP", "0")))
time.sleep(0.5)
events.terminate()
seen = {}
for line in events.stdout:
    event = json.loads(line)
    name = event.get("Actor", {}).get("Attributes", {}).get("name")
    seen.setdefault(name, {}).setdefault(event["Action"], event["timeNano"])
phases = {"total": [], "create": [], "start": [], "run": [], "remove": [], "exit": []}
for name, t0, t1 in rows:
    e = seen.get(name, {})
    ms = lambda a, b: (b - a) / 1e6
    values = {"total": ms(t0, t1)}
    if all(k in e for k in ("create", "start", "die", "destroy")):
        values.update(create=ms(t0, e["create"]), start=ms(e["create"], e["start"]), run=ms(e["start"], e["die"]),
                      remove=ms(e["die"], e["destroy"]), exit=ms(e["destroy"], t1))
    print(name, " ".join(f"{k}={v:.0f}" for k, v in values.items()))
    for k, v in values.items():
        phases[k].append(v)
for k, v in phases.items():
    if v:
        print(f"{k}: median {statistics.median(v):.0f} ms, range {min(v):.0f} to {max(v):.0f} ms, n={len(v)}")
