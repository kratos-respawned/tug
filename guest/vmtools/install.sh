#!/bin/sh
set -eu
here=$(dirname "$0")
install -m 755 "$here/tug-guest" /usr/local/bin/tug-guest
install -m 644 "$here/tug-guest.service" /etc/systemd/system/tug-guest.service
systemctl daemon-reload
systemctl enable tug-guest.service
systemctl restart tug-guest.service
echo "tug-guest is installed and running"
