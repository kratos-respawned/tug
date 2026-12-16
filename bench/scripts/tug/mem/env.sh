# Sourced by the memory scripts. They drive a second, hand-started tugd so the installed one is left alone.
#   TUG_HOME   its state directory (default ~/.tug-memory)
#   TUG_PREFIX the build to run, a folder with bin, lib and share (default build/tug)
#   STACK      folder with the stack's compose.yaml, pgdata clone and nodeapp (default bench/tmp/memstack)
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../../../.." && pwd)
export TUG_HOME=${TUG_HOME:-$HOME/.tug-memory}
export DOCKER_HOST=unix://$TUG_HOME/docker.sock
unset DOCKER_CONTEXT
STACK=${STACK:-$root/bench/tmp/memstack}
TUG_PREFIX=${TUG_PREFIX:-$root/build/tug}
tugd_bin=$TUG_PREFIX/bin/tugd
tug=$TUG_PREFIX/bin/tug
procmem=$root/bench/tmp/procmem
[ -x "$procmem" ] || { mkdir -p "$(dirname "$procmem")"; cc -O1 -o "$procmem" "$here/procmem.c" ; }
PG=core_pg_db
KAFKA=kafka
tugd_pid() { cat "$TUG_HOME/tugd.pid" 2>/dev/null; }
pg() { docker exec -e PGPASSWORD=postgres $PG "$@"; }
guest() { docker exec $PG "$@"; }

start_vm() {
  if kill -0 "$(tugd_pid)" 2>/dev/null; then return; fi
  (nohup "$tugd_bin" >> "$TUG_HOME/tugd.out" 2>&1 &)
  until docker version >/dev/null 2>&1; do sleep 0.2; done
}

stop_vm() {
  local pid; pid=$(tugd_pid)
  kill -0 "$pid" 2>/dev/null || return 0
  "$tug" stop >/dev/null 2>&1
  while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
}

source "$here/sample.sh"
