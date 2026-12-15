#!/usr/bin/env python3
"""Host and guest CPU over a span, idle or while Android scrolls Settings with adb swipes.
Usage: cpu.py <debug socket of the window host> <idle|scroll> [seconds]. Needs the dev tugd's DOCKER_HOST."""
import json, os, socket, subprocess, sys, threading, time

ADB = [os.path.expanduser("~/Library/Android/sdk/platform-tools/adb"), "-s", "127.0.0.1:15555"]
PROBE = ["docker", "run", "--rm", "--pid", "host", "alpine", "sh", "-c"]


def mac_cpu(pid):
    total = 0.0
    for part in subprocess.run(["ps", "-o", "utime=,stime=", "-p", str(pid)], capture_output=True, text=True).stdout.split():
        minutes, rest = part.split(":")
        total += int(minutes) * 60 + float(rest)
    return total


def guest_cpu():
    """Seconds of CPU of the compositor, and of Android's surfaceflinger and composer, from the VM's /proc."""
    script = ("for n in tug-compositor surfaceflinger composer@2.1-se; do t=0; for p in $(pgrep -f $n); do "
              "t=$((t + $(cut -d' ' -f14 /proc/$p/stat) + $(cut -d' ' -f15 /proc/$p/stat))); done; echo $n $t; done")
    out = subprocess.run(PROBE + [script], capture_output=True, text=True).stdout.split()
    return {out[i]: int(out[i + 1]) / 100 for i in range(0, len(out), 2)}


def swipes(stop):
    size = subprocess.run(ADB + ["shell", "wm size"], capture_output=True, text=True).stdout.split()[-1]
    width, height = (int(n) for n in size.split("x"))
    x, low, high = width // 2, height * 3 // 4, height // 4
    while not stop.is_set():
        subprocess.run(ADB + ["shell", f"input swipe {x} {low} {x} {high} 250; input swipe {x} {high} {x} {low} 250"])


def main():
    path, mode = sys.argv[1], sys.argv[2]
    seconds = float(sys.argv[3]) if len(sys.argv) > 3 else 10
    sock = socket.socket(socket.AF_UNIX)
    sock.connect(path)
    stream = sock.makefile("rw")
    def ask(**request):
        stream.write(json.dumps(request) + "\n")
        stream.flush()
        return json.loads(stream.readline())
    host = int(subprocess.run(["pgrep", "-f", "--", f"--debug-socket {path}"], capture_output=True, text=True).stdout.split()[0])
    tugd = int(open(os.path.expanduser("~/.tug-android/tugd.pid")).read())
    stop = threading.Event()
    if mode == "scroll":
        threading.Thread(target=swipes, args=(stop,), daemon=True).start()
        time.sleep(1)
    ask(do="reset")
    h0, d0, g0, t0 = mac_cpu(host), mac_cpu(tugd), guest_cpu(), time.time()
    time.sleep(seconds)
    h1, d1, g1, t1 = mac_cpu(host), mac_cpu(tugd), guest_cpu(), time.time()
    stats = ask(do="stats")
    stop.set()
    span = t1 - t0
    print(json.dumps({"mode": mode, "seconds": round(span, 1), "fps": round(stats["framesPresented"] / span, 1),
                      "hostPercent": round((h1 - h0) * 100 / span, 1), "tugdPercent": round((d1 - d0) * 100 / span, 1),
                      "guestPercent": {k: round((g1[k] - g0[k]) * 100 / span, 1) for k in g1},
                      "load": [round(x, 2) for x in os.getloadavg()], "stats": stats}))


main()
