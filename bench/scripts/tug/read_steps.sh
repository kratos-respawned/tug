#!/bin/zsh
# Usage: [TUG_HOME=~/.tug-perf2] ./read_steps.sh [label] [steps...]   npm ci on the large set, then find and
# tar twice, each in its own container on the bind mount. Prints each step's seconds (taken in the
# container) and, when libkrun was built with fs-stats.patch, its requests per FUSE opcode and host time.
# Steps default to: npm find tar find tar. With DOCKER_CONTEXT=orbstack it prints the seconds only.
home=${TUG_HOME:-$HOME/.tug}
export DOCKER_CONTEXT=${DOCKER_CONTEXT:-${${home:t}#.}}
label=${1:-steps}; (( $# )) && shift
(( $# )) || set -- npm find tar find tar
proj=${0:A:h:h:h}/tmp/proj-large
timed='s=$(date +%s.%N); "$@" >/dev/null 2>&1; rc=$?; e=$(date +%s.%N); echo "$(awk "BEGIN{print $e - $s}") rc=$rc"'
crun() { docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm -v $proj:/app -w /app node:24 sh -c "$timed" _ "$@" }
snapshot() { [[ -f $home/fs-stats.txt ]] && { sleep 1.2; cat $home/fs-stats.txt } }
for step in $@; do
  before=$(snapshot)
  case $step in
    npm) rm -rf $proj/node_modules; line=$(crun npm ci --prefer-offline --no-audit --no-fund --loglevel=error) ;;
    find) line=$(crun sh -c 'find . -type f | wc -l') ;;
    tar) line=$(crun sh -c 'tar cf - node_modules | wc -c') ;;
  esac
  after=$(snapshot)
  echo "$label $step $line load $(sysctl -n vm.loadavg)"
  [[ -n $after ]] && python3 - "$before" "$after" <<'PY'
import sys
names = "x LOOKUP FORGET GETATTR SETATTR READLINK SYMLINK x MKNOD MKDIR UNLINK RMDIR RENAME LINK OPEN READ WRITE STATFS RELEASE x FSYNC SETXATTR GETXATTR LISTXATTR REMOVEXATTR FLUSH INIT OPENDIR READDIR RELEASEDIR FSYNCDIR GETLK SETLK SETLKW ACCESS CREATE INTERRUPT BMAP DESTROY IOCTL POLL NOTIFY_REPLY BATCH_FORGET FALLOCATE READDIRPLUS RENAME2 LSEEK".split()
def ops(text):
    out = {}
    for line in text.splitlines():
        f = line.split()
        if f and f[0] == "op": out[int(f[1])] = (int(f[3]), int(f[5]))
    return out
b, a = ops(sys.argv[1]), ops(sys.argv[2])
rows = sorted(((a[op][1] - b.get(op, (0, 0))[1], op, a[op][0] - b.get(op, (0, 0))[0]) for op in a), reverse=True)
rows = [r for r in rows if r[2]]
print("   " + ", ".join(f"{names[op] if op < len(names) else op} {n} ({ns / 1e9:.2f} s)" for ns, op, n in rows))
print(f"   total {sum(r[2] for r in rows)} requests, host busy {sum(r[0] for r in rows) / 1e9:.2f} s")
PY
done
