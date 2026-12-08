#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
"$here/kernel/build.sh"
"$here/agent/build.sh"
"$here/fex/build.sh"
"$here/compositor/build.sh"
"$here/mesa/build.sh"
"$here/rootfs/build.sh"
