#!/usr/bin/env python3
# Usage: DOCKER_CONTEXT=orbstack python3 10_clock_pipe.py [samples]
# Clock skew Mac vs container over one long-lived `docker exec -i` pipe, so exec startup is not
# in the round trip. Each sample: send a line, container prints its time, skew = ctr - midpoint.
# Reports skew of the sample with the smallest round trip, plus median over all samples.
import statistics, subprocess, sys, time

samples = int(sys.argv[1]) if len(sys.argv) > 1 else 50
name = "tugbench-clockpipe"
subprocess.run(["docker", "rm", "-f", name], capture_output=True)
subprocess.run(["docker", "run", "-d", "--name", name, "alpine", "sleep", "600"], check=True, capture_output=True)
subprocess.run(["docker", "exec", name, "apk", "add", "-q", "coreutils"], check=True, capture_output=True)
p = subprocess.Popen(["docker", "exec", "-i", name, "sh", "-c", "while read l; do date -u +%s.%N; done"],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
rows = []
for _ in range(samples):
    t0 = time.time()
    p.stdin.write("x\n"); p.stdin.flush()
    c = float(p.stdout.readline())
    t1 = time.time()
    rows.append(((t1 - t0) * 1000, (c - (t0 + t1) / 2) * 1000))
    time.sleep(0.05)
p.stdin.close(); p.wait()
subprocess.run(["docker", "rm", "-f", name], capture_output=True)
rows.sort()
skews = [s for _, s in rows]
print(f"samples={samples} best_rtt_ms={rows[0][0]:.2f} skew_at_best_rtt_ms={rows[0][1]:.2f}")
print(f"skew_ms median={statistics.median(skews):.2f} min={min(skews):.2f} max={max(skews):.2f}")
print(f"rtt_ms median={statistics.median(r for r, _ in rows):.2f}")
