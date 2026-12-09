# Prints one line of numbers per race folder (share/results/race-*): STK's profile average, the 1 percent low
# from --fps-debug frame times while the race clock runs, the longest frame and when it came, what the window
# showed during the race (frames a second, and the 1 percent low from the time between frames shown), and the
# app's CPU and memory.
import glob, os, re, sys

for folder in sorted(glob.glob(os.path.join(sys.argv[1], "race-*"))):
    stk = open(os.path.join(folder, "stk.log"), errors="replace").read()
    average = re.search(r"Average FPS: ([\d.]+)", stk)
    frames = [(float(t), float(dt)) for t, dt in re.findall(r"fps: time ([\d.]+) distance [\d.]+ dt ([\d.]+)", stk)]
    racing = sorted((dt for t, dt in frames if t > 0), reverse=True)
    low = worst = when = None
    if racing:
        slowest = racing[: max(1, len(racing) // 100)]
        low = len(slowest) / sum(slowest)
        worst, when = max((dt, t) for t, dt in frames if t > 0)
    window = [l for l in open(os.path.join(folder, "window.log")) if l.startswith("frames ")]
    # The race is the longest run of seconds in which the guest sent 30 frames or more (loading screens send few).
    runs, run = [], []
    for l in window:
        guest = re.search(r"\(guest (\d+)\)", l)
        if guest and int(guest.group(1)) >= 30:
            run.append(l)
        elif run:
            runs.append(run)
            run = []
    runs.append(run)
    window = max(runs, key=len) or window
    shown = [int(l.split()[1].rstrip(",")) for l in window]
    upload = [float(re.search(r"copy\+upload ([\d.]+)", l).group(1)) for l in window]
    gaps = sorted((float(g) for l in window for m in [re.search(r"intervals ([\d.,]+)", l)] if m
                   for g in m.group(1).split(",") if g), reverse=True)
    shown_low = None
    if gaps:
        slowest = gaps[: max(1, len(gaps) // 100)]
        shown_low = 1000 * len(slowest) / sum(slowest)
    app = [l.split() for l in open(os.path.join(folder, "app.txt"))]
    cpu = [float(a[1]) for a in app if len(a) == 4] or [0]
    memory = [float(a[-1].rstrip("MB")) for a in app if a[-1].endswith("MB")]
    print(f"{os.path.basename(folder)}: avg {average.group(1) if average else '-'} fps, 1% low {low and round(low, 1)} fps,"
          f" longest frame {worst and round(worst * 1000)} ms at race time {when and round(when, 1)} s,"
          f" window {round(sum(shown) / len(shown), 1)} frames/s over {len(shown)} s (min {min(shown)}, 1% low {shown_low and round(shown_low, 1)}), copy+upload {round(sum(upload) / len(upload), 2)} ms"
          f" (max {max(upload)}), app CPU {round(sum(cpu) / len(cpu))}% (max {round(max(cpu))}%), footprint max {max(memory)} MB")
