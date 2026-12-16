#!/bin/sh
# One measured point of a running SuperTuxKart race: memory snapshot, 10 s of CPU, SurfaceFlinger's frame times.
# Usage: race.sh <label>, with the race on screen and the window host's debug socket at $HOST_SOCKET.
set -u
cd "$(dirname "$0")"
export DOCKER_HOST=unix://$TUG_HOME/docker.sock
android() { docker exec -i waydroid lxc-attach -P /var/lib/waydroid/lxc -n waydroid --clear-env -- /system/bin/sh -c "$*"; }
sh snapshot.sh "$1"
android dumpsys meminfo org.supertuxkart.stk > "$1/dumpsys-meminfo-stk.txt"
PACKAGE=org.supertuxkart.stk python3 -I ../../../spike/android/cpu.py "$HOST_SOCKET" idle 10 > "$1.jsonl"
layer=$(android dumpsys SurfaceFlinger --list | grep -m1 "supertuxkart.*(BLAST)" | tr -d '\r')
android dumpsys SurfaceFlinger --latency "'$layer'" | python3 -I -c '
import statistics, sys
rows = [l.split() for l in sys.stdin.read().splitlines()[1:]]
shown = sorted(int(r[1]) for r in rows if len(r) == 3 and 0 < int(r[1]) < 2**62)
gaps = sorted((b - a) / 1e6 for a, b in zip(shown, shown[1:]))
span = (shown[-1] - shown[0]) / 1e9
print(f"SurfaceFlinger latency, game window, last {len(shown)} frames: fps {(len(shown) - 1) / span:.1f} median ms {statistics.median(gaps):.1f} p95 ms {gaps[int(len(gaps) * 0.95)]:.1f} max ms {gaps[-1]:.1f}")' > "$1-latency.txt"
cat "$1-latency.txt" "$1.jsonl"
