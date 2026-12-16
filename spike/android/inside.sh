#!/bin/sh
# Runs as root in the tug-waydroid container: system D-Bus, waydroid init with the bound images, the dev properties,
# and Waydroid's container manager. Prints the time the manager started, for boot timing.
set -eu
# docker exec does not get the session environment Tug gave the container's first process.
WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-$(tr '\0' '\n' < /proc/1/environ | sed -n 's/^WAYLAND_DISPLAY=//p')}
mkdir -p /run/dbus
[ -S /run/dbus/system_bus_socket ] || dbus-daemon --system --fork

# LXC makes Android's cgroup under ours; cgroup v2 refuses controllers below a group that holds processes.
if [ ! -d /sys/fs/cgroup/spike ]; then
  mkdir /sys/fs/cgroup/spike
  for pid in $(cat /sys/fs/cgroup/cgroup.procs); do echo "$pid" > /sys/fs/cgroup/spike/cgroup.procs 2>/dev/null || true; done
  sed 's/\([a-z]*\)/+\1/g' /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control
fi

if [ ! -e /var/lib/waydroid/waydroid.cfg ]; then
  # Images in a preinstalled path; with -i Waydroid 1.6 downloads its own anyway.
  waydroid init -f
fi
python3 - <<'EOF'
import configparser
import os
path = "/var/lib/waydroid/waydroid.cfg"
cfg = configparser.ConfigParser()
cfg.read(path)
if not cfg.has_section("properties"):
    cfg.add_section("properties")
props = {"persist.waydroid.multi_windows": "true", "ro.debuggable": "1", "ro.adb.secure": "0", "persist.waydroid.suspend": "false"}
gpu = os.environ.get("GPU")
for props_file in ["/android/props", "/spike/gpu/props" if gpu else "", "/spike/gpu/angle.props" if gpu == "angle" else ""]:
    try:
        for line in open(props_file):
            if "=" in line and not line.startswith("#"):
                key, value = line.strip().split("=", 1)
                props[key] = value
    except FileNotFoundError:
        pass
cfg.remove_section("properties")
cfg.add_section("properties")
for key, value in props.items():
    cfg.set("properties", key, value)
with open(path, "w") as f:
    cfg.write(f)
EOF
waydroid upgrade --offline

# Phase 1a's overlay: the tree from guest/android/overlay, and a whiteout for each path in guest/android/remove.
rm -rf /var/lib/waydroid/overlay /var/lib/waydroid/overlay_rw /var/lib/waydroid/overlay_work
mkdir -p /var/lib/waydroid/overlay/vendor
if [ -d /android/overlay ]; then
  cp -a /android/overlay/. /var/lib/waydroid/overlay/
  grep -v '^#' /android/remove 2>/dev/null | while read -r path; do
    [ -n "$path" ] || continue
    mkdir -p "/var/lib/waydroid/overlay$(dirname "$path")"
    rm -rf "/var/lib/waydroid/overlay$path"
    mknod "/var/lib/waydroid/overlay$path" c 0 0
  done
fi
[ -z "${GPU:-}" ] || cp -a /spike/gpu/overlay/. /mesa/. /var/lib/waydroid/overlay/

# Waydroid binds the Wayland socket only when the session's user owns it; Tug's session socket is root's, mode 777.
chown 1000 "$WAYLAND_DISPLAY"

# D-Bus activation starts the manager with no /usr/sbin on its PATH, so without modprobe, which Waydroid calls.
pkill -f "waydroid container start" || true
PATH=/usr/sbin:/usr/bin:/sbin:/bin nohup waydroid container start > /var/log/waydroid-container.log 2>&1 &
for _ in $(seq 50); do waydroid status 2>/dev/null | grep -q "Container:.*STOPPED\|Container:.*RUNNING" && break; sleep 0.1; done
waydroid status
