# Frame rate while the picture moves: intervals longer than the gap (default 100 ms) are pauses between actions, not frames.
# Usage: python3 -I desktop-frames.py <measure-*.txt.frames> [gap ms]
import re, sys
gap = float(sys.argv[2]) if len(sys.argv) > 2 else 100
intervals = []
for line in open(sys.argv[1]):
    m = re.search(r"intervals (.*)", line)
    if m: intervals += [float(x) for x in m[1].split(",") if x]
moving = sorted(x for x in intervals if x < gap)
pauses = len(intervals) - len(moving)
p99 = moving[int(len(moving) * 0.99)]
print(f"moving frames {len(moving)}, rate {1000 * len(moving) / sum(moving):.1f} a second, 1% low {1000 / p99:.1f}, "
      f"slowest {moving[-1]:.1f} ms, pauses over {gap:.0f} ms {pauses}")
