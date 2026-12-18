FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl gnupg \
 && curl --proto '=https' -fsSL https://repo.waydro.id/waydroid.gpg -o /usr/share/keyrings/waydroid.gpg \
 && echo "deb [signed-by=/usr/share/keyrings/waydroid.gpg] https://repo.waydro.id/ noble main" > /etc/apt/sources.list.d/waydroid.list \
 && apt-get update && apt-get install -y waydroid lxc dnsmasq iptables dbus dbus-x11 socat iproute2 procps kmod \
 && rm -rf /var/lib/apt/lists/*
