#!/usr/bin/env python3
"""Checks a logcat of clicks into Android windows, each into a different app than the click before, in order.

Each such click shows as a raise (wm_focused_root_task naming the app's task) and then the press, the first
input_interaction after it, whose first window is the one that got the click. Motion before the raise goes to the
old top app, so only the first interaction after each raise counts.
Usage: rt-clicks.py <logcat file> <package> ... (the package of the window clicked, one per click).
"""
import re
import sys

log, expected = sys.argv[1], sys.argv[2:]
clicks = []
for line in open(log, encoding="utf-8", errors="replace"):
    raised = re.search(r"wm_focused_root_task.*\[0,0,(\d+),(\d+),", line)
    if raised:
        clicks.append({"raised": line[:18], "task": raised.group(1), "got": None})
    elif "input_interaction" in line and clicks and clicks[-1]["got"] is None:
        window = re.search(r"Interaction with: \S+ ([^/ ]+)/", line)
        clicks[-1]["got"] = window.group(1) if window else "?"
        clicks[-1]["pressed"] = line[:18]
landed = 0
for number, want in enumerate(expected, 1):
    click = clicks[number - 1] if number <= len(clicks) else {"raised": "-", "task": "-", "got": "nothing", "pressed": "-"}
    ok = click["got"] == want
    landed += ok
    print(f"click {number:2}  raised task {click['task']:3} at {click['raised']}  press at {click.get('pressed', '-')}"
          f"  wanted {want:38} got {str(click['got']):38} {'ok' if ok else 'WRONG'}")
print(f"{landed} of {len(expected)} clicks landed in the window clicked; {len(clicks)} raises in the log")
sys.exit(0 if landed == len(expected) == len(clicks) else 1)
