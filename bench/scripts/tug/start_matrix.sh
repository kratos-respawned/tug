#!/bin/sh
# Usage: start_matrix.sh <label>   10 back to back and 10 spaced runs of docker run --rm alpine true, plus runc and --network none.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tug=$here/../../../build/tug/bin/tug
export DOCKER_CONTEXT=tug
echo "#### $1"
top -l 2 -o cpu -n 5 -stats command,cpu | tail -5 | tr -s ' ' | tr '\n' ';'; echo; uptime
$tug stop >/dev/null; $tug start
for flags in "" "--runtime runc" "--network none"; do
  echo "== back to back $flags"; $here/start_split.py 10 $flags | grep -v ^tugbench
  echo "== 0.5 s apart $flags"; GAP=0.5 $here/start_split.py 10 $flags | grep -v ^tugbench
done
