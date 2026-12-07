#!/usr/bin/env python3
"""Drives app sessions of the tug-frames VM for the phase 5 gate: starts a session, takes it over with a window host
that has a debug socket, and measures. Usage: gate.py <check> [...]."""
import json, os, socket, subprocess, sys, time

HOME = os.path.expanduser("~/.tug-frames")
ROOT = "/Users/kratos/hehe/tug-frames"
TUG = f"{ROOT}/build/tug/bin/tug"
APP = f"{ROOT}/build/tug/Tug Linux App.app"
ENV = dict(os.environ, TUG_HOME=HOME)
CTX = ["--context", "tug-frames"]


def run(*args, check=True):
    return subprocess.run(args, env=ENV, capture_output=True, text=True, check=check).stdout.strip()


def sessions():
    return json.loads(run(TUG, "app", "windows", "--json"))


def start(*command, image="tug-gui-test"):
    return run(TUG, "app", "run", "--image", image, "--", *command)


def host_pids(session):
    out = run("pgrep", "-f", f"tugapp --session {session}( |$)", check=False)
    return [int(p) for p in out.split()]


class Host:
    """A window host for the session with a debug socket; the one tugd opened quits when this one attaches."""

    def __init__(self, session):
        self.session = session
        self.path = f"/private/tmp/claude-501/s/364238928368/scratchpad/debug-{session}.sock"
        if os.path.exists(self.path):
            os.unlink(self.path)
        deadline = time.time() + 10
        while not host_pids(session) and time.time() < deadline:
            time.sleep(0.2)
        subprocess.run(["open", "-n", "-a", APP, "--env", f"TUG_HOME={HOME}", "--args", "--session", session,
                        "--debug-socket", self.path], check=True)
        while not os.path.exists(self.path):
            time.sleep(0.1)
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(self.path)
        self.file = self.sock.makefile("rw")
        self.pid = int(run("pgrep", "-f", "--", f"--debug-socket {self.path}"))
        while not self.windows():
            time.sleep(0.1)

    def ask(self, **request):
        self.file.write(json.dumps(request) + "\n")
        self.file.flush()
        return json.loads(self.file.readline())

    def windows(self):
        return self.ask(do="windows")["windows"]

    def cpu(self):
        out = run("ps", "-o", "utime=,stime=", "-p", str(self.pid))
        def seconds(text):
            minutes, rest = text.split(":")
            return int(minutes) * 60 + float(rest)
        return sum(seconds(part) for part in out.split())


def compositor_cpu():
    out = subprocess.run(["docker", *CTX, "exec", "probe", "sh", "-c",
                          "pid=$(pgrep -n tug-compositor); cut -d' ' -f14,15 /proc/$pid/stat"],
                         capture_output=True, text=True).stdout.split()
    return (int(out[0]) + int(out[1])) / 100


def measure(host, seconds):
    host.ask(do="reset")
    h0, c0, t0 = host.cpu(), compositor_cpu(), time.time()
    time.sleep(seconds)
    h1, c1, t1 = host.cpu(), compositor_cpu(), time.time()
    stats = host.ask(do="stats")
    span = t1 - t0
    return {"fps": round(stats["framesPresented"] / span, 1), "host": round((h1 - h0) * 100 / span, 1),
            "compositor": round((c1 - c0) * 100 / span, 1), "load": os.getloadavg()[0], "stats": stats}


def stop(session, host=None):
    run(TUG, "app", "stop", session, check=False)
    deadline = time.time() + 10
    while host_pids(session) and time.time() < deadline:
        time.sleep(0.2)


if __name__ == "__main__":
    check = sys.argv[1]
    if check == "bench":
        # gate.py bench <seconds> <bench args...>: fps, host and compositor CPU while tug-gui-bench runs
        seconds = int(sys.argv[2])
        session = start("tug-gui-bench", *sys.argv[3:], str(seconds + 15))
        host = Host(session)
        time.sleep(5)
        print(json.dumps(measure(host, seconds)))
        stop(session)
    elif check == "idle":
        # An idle terminal: no frames, no CPU on either side.
        session = start("foot", "sh", "-c", "sleep 600")
        host = Host(session)
        time.sleep(4)
        print(json.dumps(measure(host, 20)))
        stop(session)
    elif check == "typing":
        # 200 keys into cat in foot: all arrive in order; key to frame delay from the host's measurements.
        session = start("foot", "sh", "-c", "cat > /tmp/typed")
        host = Host(session)
        time.sleep(2)
        container = [s for s in sessions() if s["id"] == session][0]["container"]
        letters = "abcdefghijklmnopqrstuvwxyz"
        codes = {c: k for c, k in zip(letters, [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6])}
        text = "".join(letters[i % 26] for i in range(199))
        host.ask(do="reset")
        for letter in text:
            host.ask(do="key", key=codes[letter])
            time.sleep(0.03)
        host.ask(do="key", key=36)
        time.sleep(1)
        typed = subprocess.run(["docker", *CTX, "exec", container, "cat", "/tmp/typed"], capture_output=True, text=True).stdout
        stats = host.ask(do="stats")
        print(json.dumps({"keys": 200, "match": typed == text + "\n", "typed": len(typed), "keyToFrame": stats["keyToFrame"]}))
        stop(session)
    elif check == "resize":
        # 800x600 to 1600x1000 over 2 s: the app follows, and the last frame has the window's size.
        session = start("foot", "sh", "-c", "while :; do date; sleep 0.2; done")
        host = Host(session)
        time.sleep(1.5)
        surface = host.windows()[0]["surface"]
        host.ask(do="resize", surface=surface, width=800, height=600, seconds=0.2)
        time.sleep(1)
        host.ask(do="reset")
        host.ask(do="resize", surface=surface, width=1600, height=1000, seconds=2)
        time.sleep(1.5)
        window = host.windows()[0]
        app = [w for s in sessions() if s["id"] == session for w in s["windows"]][0]
        print(json.dumps({"window": [window["width"], window["height"]], "app": [app["width"], app["height"]],
                          "framesDuringResize": host.ask(do="stats")["framesPresented"], "windowNumber": window["window"]}))
        stop(session)
    elif check == "popup":
        # gtk4-demo's main menu near the screen's right edge: the popup lands on screen, a click outside closes it.
        session = start("gtk4-demo")
        host = Host(session)
        time.sleep(3)
        main = host.windows()[0]
        screen = subprocess.run(["osascript", "-l", "JavaScript", "-e",
                                 "ObjC.import('AppKit'); $.NSScreen.mainScreen.visibleFrame.size.width"],
                                capture_output=True, text=True).stdout.strip()
        host.ask(do="window", surface=main["surface"], action="move", x=float(screen) - main["width"] + 40, y=60)
        time.sleep(0.5)
        host.ask(do="click", surface=main["surface"], x=main["width"] - 152, y=22)
        time.sleep(1)
        popups = [w for w in host.windows() if w["kind"] == "popup"]
        shown = [{k: p[k] for k in ("x", "y", "width", "height", "visible")} for p in popups]
        host.ask(do="click", surface=main["surface"], x=200, y=400)
        time.sleep(1)
        left = [w for w in host.windows() if w["kind"] == "popup" and w["visible"]]
        print(json.dumps({"popups": shown, "screenWidth": screen, "afterClickOutside": len(left)}))
        stop(session)
    elif check == "clipboard":
        # Mac to Linux and back with non-ASCII text.
        text = "Grüße, 東京 ✓ — naïve"
        session = start("foot", "sh", "-c", "sleep 600")
        host = Host(session)
        time.sleep(2)
        container = [s for s in sessions() if s["id"] == session][0]["container"]
        subprocess.run(["pbcopy"], input=text, text=True, env=dict(os.environ, LANG="en_US.UTF-8"))
        host.ask(do="window", surface=host.windows()[0]["surface"], action="key")
        host.ask(do="key", key=0, flags=["shift"])
        time.sleep(1)
        env = ["env", "XDG_RUNTIME_DIR=/run/tug/gui", "WAYLAND_DISPLAY=" + [e for e in run("docker", *CTX, "exec", container, "env").split("\n") if e.startswith("WAYLAND_DISPLAY=")][0].split("=", 1)[1]]
        pasted = subprocess.run(["docker", *CTX, "exec", container, *env, "wl-paste", "-n"], capture_output=True, text=True, timeout=20).stdout
        back = "Ça va, Linux → Mac ✓"
        subprocess.Popen(["docker", *CTX, "exec", container, *env, "wl-copy", back])
        time.sleep(2)
        mac = subprocess.run(["pbpaste"], capture_output=True, text=True, env=dict(os.environ, LANG="en_US.UTF-8")).stdout
        print(json.dumps({"macToLinux": pasted == text, "pasted": pasted, "linuxToMac": mac == back, "mac": mac}, ensure_ascii=False))
        stop(session)
    elif check == "crash":
        # kill -9 the host; a new one within 30 s gets the same windows with content.
        session = start("foot", "sh", "-c", "while :; do date; sleep 0.5; done")
        host = Host(session)
        time.sleep(2)
        before = [(w["surface"], w["width"], w["height"]) for w in host.windows()]
        os.kill(host.pid, 9)
        time.sleep(3)
        again = Host(session)
        time.sleep(2)
        after = [(w["surface"], w["width"], w["height"]) for w in again.windows()]
        stats = again.ask(do="stats")
        print(json.dumps({"before": before, "after": after, "framesSinceReattach": stats["framesPresented"],
                          "state": [s["host"] for s in sessions() if s["id"] == session]}))
        stop(session)
