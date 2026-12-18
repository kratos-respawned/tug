#!/bin/sh
# The Mac's cost of the dev tugd's VM with no Android instance running, after a longer settle than rt-phase1d.sh's
# `cost` step gives (it takes 30 s, too short right after instances stopped). Usage: out=<dir> rt-empty.sh [settle seconds]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/rt-phase1d.sh" lib
stop_all
settle "${1:-100}"
sample "empty VM, settled ${1:-100} s"
