# Sourced by the spike scripts: the dev tugd only, never the installed Tug.
export TUG_HOME=${TUG_HOME:-$HOME/.tug-android}
export DOCKER_HOST=unix://$TUG_HOME/docker.sock
unset DOCKER_CONTEXT
root=$(cd "$(dirname "$0")/../.." && pwd)
tug="$root/build/tug/bin/tug"
adb=$HOME/Library/Android/sdk/platform-tools/adb
images="$root/build/android/images"
adb_port=${ADB_PORT:-15555}
