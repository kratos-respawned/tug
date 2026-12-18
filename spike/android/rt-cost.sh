#!/bin/sh
# Wraps one of phase 1d/2's measuring scripts for the cost A/B: waits once if the Mac's load is above 8, then
# records the date, battery, load and free memory before and after the run, into $out/<name>-env.txt.
# Usage: out=<dir> rt-cost.sh <name> <command> [args...]   (the command writes its own files into $out)
set -u
name=$1; shift
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
env_line() { echo "$(date +%T) $(pmset -g batt | sed -n '1p;2p' | tr '\n\t' '  ') load $(sysctl -n vm.loadavg) free $(memory_pressure | sed -n 's/.*free percentage: //p')"; }
busy() { [ "$(load1 | awk '{print ($1 > 8)}')" = 1 ]; }
load1() { sysctl -n vm.loadavg | awk '{print $2}'; }
{
  if busy; then echo "load $(load1) above 8 at the start, waiting 120 s once"; sleep 120; fi
  busy && echo "load still $(load1) above 8 after the wait, ran anyway"
  echo "before: $(env_line)"
  "$@"; status=$?
  echo "after: $(env_line)"
  echo "exit $status"
} > "$out/$name-env.txt" 2>&1
cat "$out/$name-env.txt"
