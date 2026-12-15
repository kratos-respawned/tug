#!/bin/sh
# Runs a waydroid command as Ubuntu's user ubuntu (uid 1000) with a shared session bus, on the Tug session's Wayland socket.
# Usage, as root in the container: as-dev.sh session start | show-full-ui | app launch <package> | ...
set -eu
# docker exec does not get the session environment Tug gave the container's first process.
WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-$(tr '\0' '\n' < /proc/1/environ | sed -n 's/^WAYLAND_DISPLAY=//p')}
runtime=/run/user/1000
mkdir -p $runtime/pulse && chown -R 1000 $runtime && chmod 700 $runtime
# LXC fails the whole start when the PulseAudio socket Waydroid binds is missing; sound is off in the spike.
[ -S $runtime/pulse/native ] || python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' $runtime/pulse/native
exec su ubuntu -s /bin/sh -c '
  export XDG_RUNTIME_DIR='$runtime' WAYLAND_DISPLAY='"$WAYLAND_DISPLAY"' DBUS_SESSION_BUS_ADDRESS=unix:path='$runtime'/bus
  [ -S '$runtime'/bus ] || dbus-daemon --session --fork --address=$DBUS_SESSION_BUS_ADDRESS
  exec waydroid "$@"' waydroid "$@"
