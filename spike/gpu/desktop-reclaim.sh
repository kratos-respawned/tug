#!/bin/sh
# Gives the desktop guest's idle page cache back to the Mac, as Tug's agent does for its own VM: every 30 s, if the disk
# read less than 1 MB since the last look, drop clean page cache and compact memory, so free page reporting can return
# whole 128 KiB blocks. Run as root in the guest: sh desktop-reclaim.sh install | once
set -eu
case "$1" in
once)
  sync
  echo 1 > /proc/sys/vm/drop_caches
  echo 1 > /proc/sys/vm/compact_memory
  ;;
install)
  cat > /usr/local/sbin/tug-reclaim <<'EOF'
#!/bin/sh
state=/run/tug-reclaim.sectors
read_now=$(awk '$3 == "vda" {print $6}' /proc/diskstats)
read_before=$(cat "$state" 2>/dev/null || echo 0)
echo "$read_now" > "$state"
[ $((read_now - read_before)) -lt 2048 ] || exit 0
echo 1 > /proc/sys/vm/drop_caches
echo 1 > /proc/sys/vm/compact_memory
EOF
  chmod 755 /usr/local/sbin/tug-reclaim
  printf '[Unit]\nDescription=Give idle page cache back to the Mac\n[Service]\nType=oneshot\nExecStart=/usr/local/sbin/tug-reclaim\n' \
    > /etc/systemd/system/tug-reclaim.service
  printf '[Unit]\nDescription=Give idle page cache back to the Mac\n[Timer]\nOnBootSec=60\nOnUnitActiveSec=30\nAccuracySec=5\n[Install]\nWantedBy=timers.target\n' \
    > /etc/systemd/system/tug-reclaim.timer
  systemctl daemon-reload
  systemctl enable --now tug-reclaim.timer
  ;;
esac
