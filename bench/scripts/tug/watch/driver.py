#!/usr/bin/env python3
# Usage: driver.py TREE ACK ROUNDS   Changes TREE on the Mac and times, on the Mac's clock, how long until
# each watcher in the container logs the change in ACK. Also checks that nothing touched the Mac files.
import hashlib, os, statistics, sys, time

tree, ack, rounds = sys.argv[1], sys.argv[2], int(sys.argv[3])
watchers = ["inotify", "recursive", "flat", "chokidar", "nodemon"]
offsets = {}

def log(watcher):
    try:
        with open(f"{ack}/{watcher}.log", "rb") as f:
            f.seek(offsets.get(watcher, 0))
            return f.read().decode(errors="replace")
    except FileNotFoundError:
        return ""

def mark():
    for watcher in watchers:
        try: offsets[watcher] = os.path.getsize(f"{ack}/{watcher}.log")
        except FileNotFoundError: offsets[watcher] = 0

def names(watcher, line):
    word = line.split(" ", 1)[-1].strip()
    return word[len("/w/"):].rstrip("/") if watcher == "inotify" else word

def seen(watcher, wanted, text):
    if watcher == "nodemon":
        return "started" in text
    flat = {wanted, wanted.split("/")[0]} if watcher == "flat" else {wanted}
    return any(names(watcher, line) in flat for line in text.splitlines())

def state(path):
    info = os.lstat(path)
    with open(path, "rb") as f:
        return info.st_mtime_ns, info.st_mode, hashlib.sha256(f.read()).hexdigest()

def snapshot(folder):
    return {os.path.join(d, n): state(os.path.join(d, n)) for d, _, files in os.walk(folder) for n in files}

def write(path, text):
    with open(path, "w") as f:
        f.write(text)

def change(kind, i):
    p = lambda name: os.path.join(tree, name)
    if kind == "create":
        write(p(f"new{i}.txt"), f"new {i}\n"); return f"new{i}.txt"
    if kind == "edit in place":
        with open(p("edit.txt"), "a") as f: f.write(f"line {i}\n")
        return "edit.txt"
    if kind == "save by rename":
        write(p(f".save{i}.tmp"), f"saved {i}\n"); os.rename(p(f".save{i}.tmp"), p("save.txt")); return "save.txt"
    if kind == "rename":
        os.rename(p(f"new{i}.txt"), p(f"moved{i}.txt")); return f"moved{i}.txt"
    if kind == "delete":
        os.remove(p(f"moved{i}.txt")); return f"moved{i}.txt"
    if kind == "new folder with a file":
        os.mkdir(p(f"dir{i}")); write(p(f"dir{i}/f.txt"), f"in dir {i}\n"); return f"dir{i}/f.txt"

kinds = ["create", "edit in place", "save by rename", "rename", "delete", "new folder with a file"]
times = {(k, w): [] for k in kinds for w in watchers}
misses = {(k, w): 0 for k in kinds for w in watchers}
first_events = {}
stable_before = snapshot(os.path.join(tree, "stable"))
left_by_mac = {}
for i in range(rounds):
    for kind in kinds:
        mark()
        start = time.perf_counter()
        wanted = change(kind, i)
        if os.path.exists(os.path.join(tree, wanted)):
            left_by_mac[wanted] = state(os.path.join(tree, wanted))
        waiting = set(watchers)
        while waiting and time.perf_counter() - start < 3:
            for watcher in list(waiting):
                if seen(watcher, wanted, log(watcher)):
                    times[(kind, watcher)].append(time.perf_counter() - start)
                    waiting.discard(watcher)
            time.sleep(0.001)
        for watcher in waiting:
            misses[(kind, watcher)] += 1
        time.sleep(0.6)
        if i == 0:
            first_events[kind] = {w: log(w).strip().replace("\n", " | ") for w in watchers}

print("== events seen for the first round of each change")
for kind in kinds:
    for watcher in watchers:
        print(f"{kind:24} {watcher:10} {first_events[kind][watcher]}")
print(f"\n== latency from the Mac change to the event in the container, ms, {rounds} rounds")
print(f"{'change':24} " + " ".join(f"{w:>18}" for w in watchers))
everything = []
for kind in kinds:
    cells = []
    for watcher in watchers:
        values = times[(kind, watcher)]
        everything += values if watcher != "nodemon" else []
        cell = f"{statistics.median(values)*1000:.0f} / {max(values)*1000:.0f}" if values else "none"
        cells.append(f"{cell + (f' ({misses[(kind, watcher)]} missed)' if misses[(kind, watcher)] else ''):>18}")
    print(f"{kind:24} " + " ".join(cells))
print("(median / worst)")
if everything:
    print(f"all inotify, fs.watch and chokidar events: median {statistics.median(everything)*1000:.0f} ms, worst {max(everything)*1000:.0f} ms, {len(everything)} events")
missed = sum(misses.values())
print(f"RESULT {'PASS' if missed == 0 else 'FAIL'} events: {missed} changes not seen by a watcher within 3 s")

time.sleep(1)
stable_same = snapshot(os.path.join(tree, "stable")) == stable_before
changed = [name for name, before in left_by_mac.items() if os.path.exists(os.path.join(tree, name)) and state(os.path.join(tree, name)) != before]
untouched = stable_same and not changed
print(f"RESULT {'PASS' if untouched else 'FAIL'} Mac files untouched: {len(stable_before)} unchanged files keep sha256, mode and mtime: {stable_same}; "
      f"{len(left_by_mac)} files the Mac changed are as the Mac left them after the events: {not changed} {changed[:5]}")
