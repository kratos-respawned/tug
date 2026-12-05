#!/bin/zsh
# Usage: ./fs_breakdown.sh [label]   Needs Tug running a libkrun built with fs-stats.patch, which writes
# per FUSE opcode counts and host time to ~/.tug/fs-stats.txt every second. Prints for npm ci, find and
# tar on the large set: wall time, requests per opcode with host time, and strace -c -w of the guest side.
source ${0:A:h}/tug.sh
label=${1:-breakdown}
proj=${0:A:h:h:h}/tmp/proj-large
stats=$HOME/.tug/fs-stats.txt
img=tugbench-node-strace
crun() { docker run --rm --name tugbench-npm -v tugbench-npmcache:/root/.npm -v $proj:/app -w /app "$@"; }
names=(x LOOKUP FORGET GETATTR SETATTR READLINK SYMLINK x MKNOD MKDIR UNLINK RMDIR RENAME LINK OPEN READ WRITE STATFS RELEASE x FSYNC SETXATTR GETXATTR LISTXATTR REMOVEXATTR FLUSH INIT OPENDIR READDIR RELEASEDIR FSYNCDIR GETLK SETLK SETLKW ACCESS CREATE INTERRUPT BMAP DESTROY IOCTL POLL NOTIFY_REPLY BATCH_FORGET FALLOCATE READDIRPLUS RENAME2 LSEEK)

snapshot() { sleep 1.5; cat $stats }
report() {
  awk -v names="${(j: :)names}" -v wall=$3 '
    BEGIN { n = split(names, nm, " ") }
    FNR == NR { if ($1 == "op") { c0[$2] = $4; t0[$2] = $6; e0[$2] = $8; s0[$2] = $10 } else { w0 = $2; i0 = $4 } next }
    $1 == "op" { c = $4 - c0[$2]; if (c == 0) next; t = ($6 - t0[$2]) / 1e9; total += t; reqs += c
                 printf "  %-12s %7d requests  host %6.3f s  %5.1f us each  errors %d  over 100us %d\n", nm[$2 + 1], c, t, t / c * 1e6, $8 - e0[$2], $10 - s0[$2] }
    $1 == "wakeups" { w = $2 - w0; idle = ($4 - i0) / 1e9 }
    END { printf "  total %d requests, host busy %.3f s of %.3f s wall, %.1f us per request on the host, worker wakeups %d\n", reqs, total, wall, total / reqs * 1e6, w }
  ' $1 $2
}
measure() {
  local what=$1; shift
  local before=$(mktemp) after=$(mktemp)
  snapshot > $before
  local t0=$EPOCHREALTIME
  "$@" >/dev/null 2>&1
  local wall=$(( EPOCHREALTIME - t0 ))
  snapshot > $after
  echo "== $label $what (wall including container start $(printf %.3f $wall) s)"
  report $before $after $wall
  rm -f $before $after
}
zmodload zsh/datetime
npm=(npm ci --prefer-offline --no-audit --no-fund --loglevel=error)

rm -rf $proj/node_modules; crun $img $npm >/dev/null 2>&1
rm -rf $proj/node_modules; measure "npm ci" crun $img $npm
measure "find" crun $img sh -c 'find . -type f | wc -l'
measure "tar" crun $img sh -c 'tar cf - node_modules | wc -c'
measure "find again" crun $img sh -c 'find . -type f | wc -l'
measure "tar again" crun $img sh -c 'tar cf - node_modules | wc -c'
measure "stat of a missing name x20000" crun $img node -e 'for (let i = 0; i < 20000; i++) try { require("fs").statSync("/app/nope") } catch {}'
measure "open+close of one file x20000" crun $img node -e 'const fs = require("fs"); for (let i = 0; i < 20000; i++) fs.closeSync(fs.openSync("/app/package.json"))'
for what in probe_missing probe_open; do
  [[ $what == probe_missing ]] && code='const t=process.hrtime.bigint(); for (let i = 0; i < 20000; i++) try { require("fs").statSync("/app/nope") } catch {}; console.log(Number(process.hrtime.bigint()-t)/20000/1000)'
  [[ $what == probe_open ]] && code='const fs=require("fs"); const t=process.hrtime.bigint(); for (let i = 0; i < 20000; i++) fs.closeSync(fs.openSync("/app/package.json")); console.log(Number(process.hrtime.bigint()-t)/20000/1000)'
  echo "== $label $what: $(crun $img node -e $code) us per call in the guest"
done

echo "== $label strace -f -c -w of npm ci (guest wall time per syscall, strace slows the run)"
rm -rf $proj/node_modules
crun --cap-add SYS_PTRACE $img sh -c "strace -f -c -w -o /tmp/s $npm >/dev/null 2>&1; head -30 /tmp/s"
echo "== $label strace -c -w of tar"
crun --cap-add SYS_PTRACE $img sh -c "strace -f -c -w -o /tmp/s sh -c 'tar cf - node_modules | wc -c' >/dev/null 2>&1; head -20 /tmp/s"
