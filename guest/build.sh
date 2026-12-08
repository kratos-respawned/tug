#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
context=${BUILD_CONTEXT:-orbstack}
docker --context "$context" version >/dev/null 2>&1 || { echo "the Docker engine $context is not running; start it or set BUILD_CONTEXT" >&2; exit 1; }
"$here/kernel/build.sh"
"$here/agent/build.sh"
"$here/fex/build.sh"
"$here/compositor/build.sh"
"$here/mesa/build.sh"
"$here/rootfs/build.sh"
