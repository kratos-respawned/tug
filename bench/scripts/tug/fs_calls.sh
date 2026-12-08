#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-perf] ./fs_calls.sh [label] [command...]   Needs perf_vm.sh started with a libkrun built with
# fs-stats.patch and "syscount". Runs the command (default npm ci on the large set) in a container with
# the bind mount and prints, per FUSE opcode, the requests, host time and every Mac call made for it.
home=${TUG_HOME:-$HOME/.tug-perf}
export DOCKER_CONTEXT=${${home:t}#.}
label=${1:-calls}; shift
proj=${0:A:h:h:h}/tmp/proj-large
(( $# )) || { set -- npm ci --prefer-offline --no-audit --no-fund --loglevel=error; rm -rf $proj/node_modules }
before=$(mktemp -d)
sleep 1.5; cp $home/fs-stats.txt $home/syscalls.txt $before/
zmodload zsh/datetime; t0=$EPOCHREALTIME
docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm -v $proj:/app -w /app node:24 "$@" >/dev/null 2>&1
wall=$(( EPOCHREALTIME - t0 ))
sleep 1.5
echo "== $label: $* (wall with container start $(printf %.2f $wall) s, load $(sysctl -n vm.loadavg))"
python3 - $before $home <<'PY'
import sys, collections
names = "x LOOKUP FORGET GETATTR SETATTR READLINK SYMLINK x MKNOD MKDIR UNLINK RMDIR RENAME LINK OPEN READ WRITE STATFS RELEASE x FSYNC SETXATTR GETXATTR LISTXATTR REMOVEXATTR FLUSH INIT OPENDIR READDIR RELEASEDIR FSYNCDIR GETLK SETLK SETLKW ACCESS CREATE INTERRUPT BMAP DESTROY IOCTL POLL NOTIFY_REPLY BATCH_FORGET FALLOCATE READDIRPLUS RENAME2 LSEEK".split()
def ops(path):
    out = {}
    for line in open(path):
        f = line.split()
        if f[0] == "op": out[int(f[1])] = (int(f[3]), int(f[5]))
    return out
def calls(path):
    out = collections.defaultdict(dict)
    for line in open(path):
        f = line.split()
        out[int(f[1])][f[3]] = (int(f[5]), int(f[7]))
    return out
b, a = ops(sys.argv[1] + "/fs-stats.txt"), ops(sys.argv[2] + "/fs-stats.txt")
cb, ca = calls(sys.argv[1] + "/syscalls.txt"), calls(sys.argv[2] + "/syscalls.txt")
rows = []
for op, (n, ns) in a.items():
    n0, ns0 = b.get(op, (0, 0))
    if n - n0: rows.append((ns - ns0, op, n - n0))
total = sum(r[0] for r in rows); requests = sum(r[2] for r in rows); in_calls = 0; ncalls = 0
for ns, op, n in sorted(rows, reverse=True):
    name = names[op] if op < len(names) else str(op)
    spent = 0; parts = []
    for call, (c, t) in sorted(ca.get(op, {}).items(), key=lambda kv: -kv[1][1]):
        c0, t0 = cb.get(op, {}).get(call, (0, 0))
        if c - c0:
            parts.append(f"{call} {(c - c0) / n:.2f}x {(t - t0) / (c - c0) / 1e3:.1f}us")
            spent += t - t0; ncalls += c - c0
    in_calls += spent
    print(f"  {name:<11} {n:>7}  host {ns / 1e9:6.3f} s  {ns / n / 1e3:6.1f} us each, {spent / n / 1e3:6.1f} in Mac calls: " + ", ".join(parts))
print(f"  total {requests} requests, host busy {total / 1e9:.3f} s, {in_calls / 1e9:.3f} s of it inside {ncalls} Mac calls")
PY
rm -rf $before
