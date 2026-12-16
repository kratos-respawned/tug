#!/usr/bin/env python3
"""Host and guest CPU over a span, idle or while Android scrolls Settings with adb swipes.
Usage: cpu.py <debug socket of the window host> <idle|scroll> [seconds]. Needs the dev tugd's DOCKER_HOST; TUG_HOME and
ADB_PORT pick the dev home. Frame times are Android's own (dumpsys gfxinfo) for PACKAGE, Settings by default."""
import json, os, socket, subprocess, sys, threading, time

ADB = [os.path.expanduser("~/Library/Android/sdk/platform-tools/adb"), "-s", f"127.0.0.1:{os.environ.get('ADB_PORT', '15555')}"]
HOME = os.environ.get("TUG_HOME", os.path.expanduser("~/.tug-android"))
PACKAGE = os.environ.get("PACKAGE", "com.android.settings")
PROBE = ["docker", "run", "--rm", "--pid", "host", "alpine", "sh", "-c"]


def mac_cpu(pid):
    total = 0.0
    for part in subprocess.run(["ps", "-o", "utime=,stime=", "-p", str(pid)], capture_output=True, text=True).stdout.split():
        minutes, rest = part.split(":")
        total += int(minutes) * 60 + float(rest)
    return total


def guest_cpu():
    """Seconds of CPU of the compositor, and of Android's surfaceflinger, composer and app, from the VM's /proc."""
    script = (f"for n in tug-compositor surfaceflinger composer@2.1-se {PACKAGE}; do t=0; for p in $(pgrep -f $n); do "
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
    tugd = int(open(os.path.join(HOME, "tugd.pid")).read())
    stop = threading.Event()
    if mode == "scroll":
        threading.Thread(target=swipes, args=(stop,), daemon=True).start()
        time.sleep(1)
    subprocess.run(ADB + ["shell", f"dumpsys gfxinfo {PACKAGE} reset"], capture_output=True)
    ask(do="reset")
    h0, d0, g0, t0 = mac_cpu(host), mac_cpu(tugd), guest_cpu(), time.time()
    time.sleep(seconds)
    h1, d1, g1, t1 = mac_cpu(host), mac_cpu(tugd), guest_cpu(), time.time()
    stats = ask(do="stats")
    stop.set()
    gfxinfo = subprocess.run(ADB + ["shell", f"dumpsys gfxinfo {PACKAGE}"], capture_output=True, text=True).stdout
    frames = {line.split(":")[0].strip(): line.split(":", 1)[1].strip() for line in gfxinfo.splitlines()
              if line.startswith(("Total frames rendered", "Janky frames:", "50th", "90th", "95th", "99th"))}
    span = t1 - t0
    print(json.dumps({"mode": mode, "seconds": round(span, 1), "fps": round(stats["framesPresented"] / span, 1),
                      "hostPercent": round((h1 - h0) * 100 / span, 1), "tugdPercent": round((d1 - d0) * 100 / span, 1),
                      "guestPercent": {k: round((g1[k] - g0[k]) * 100 / span, 1) for k in g1},
                      "load": [round(x, 2) for x in os.getloadavg()], "android": frames, "stats": stats}))


main()
