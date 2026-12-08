# FUSE requests per opcode between snapshots of fs-stats.txt taken every 15 s (fs-stats.patch).
# usage: python3 ops_delta.py <snapshots file> [snapshots per row, default 4]
import sys
names = {1: "LOOKUP", 2: "FORGET", 3: "GETATTR", 4: "SETATTR", 14: "OPEN", 15: "READ", 16: "WRITE", 18: "RELEASE",
         20: "FSYNC", 22: "GETXATTR", 25: "FLUSH", 27: "OPENDIR", 28: "READDIR", 29: "RELEASEDIR", 34: "ACCESS",
         35: "CREATE", 42: "BATCH_FORGET", 44: "READDIRPLUS", 46: "LSEEK", 10: "UNLINK", 12: "RENAME", 9: "MKDIR"}
snaps, current = [], None
for line in open(sys.argv[1]):
    if line.startswith("== "):
        current = [line[3:].strip(), {}]
        snaps.append(current)
    elif line.startswith("op ") and current:
        f = line.split()
        current[1][int(f[1])] = int(f[3])
step = int(sys.argv[2]) if len(sys.argv) > 2 else 4
for a, b in zip(snaps[::step], snaps[step::step]):
    delta = {op: b[1].get(op, 0) - a[1].get(op, 0) for op in b[1]}
    delta = {op: n for op, n in delta.items() if n}
    top = sorted(delta.items(), key=lambda x: -x[1])[:7]
    print(f"{a[0]}-{b[0]} total {sum(delta.values()):8d}  " + " ".join(f"{names.get(op, op)}={n}" for op, n in top))
