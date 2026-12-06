# Sourced instead of env.sh to run the same load on OrbStack: a throwaway copy of the stack, project tugbench-memstack.
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=$(cd "$here/../../../.." && pwd)
export DOCKER_CONTEXT=orbstack
unset DOCKER_HOST
STACK=${STACK:-$root/bench/tmp/orbstack}
procmem=$root/bench/tmp/procmem
[ -x "$procmem" ] || cc -O1 -o "$procmem" "$here/procmem.c"
PG=tugbench-memstack-database-1
KAFKA=tugbench-memstack-kafka-1
tugd_pid() { pgrep -f "OrbStack Helper.app/Contents/MacOS/OrbStack Helper" | head -1; }
pg() { docker exec -e PGPASSWORD=postgres $PG "$@"; }
guest() { docker exec $PG "$@"; }
start_vm() { :; }
stop_vm() { :; }
source "$here/sample.sh"
