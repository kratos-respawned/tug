ARG IMAGE
FROM ${IMAGE}
ARG USER
RUN userdel --remove ubuntu 2>/dev/null; \
    apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends systemd systemd-sysv dbus sudo locales \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --create-home --uid 1000 --shell /bin/bash --groups sudo "$USER" \
 && echo "$USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/tug \
 && chmod 440 /etc/sudoers.d/tug \
 && systemctl mask systemd-networkd.service systemd-networkd.socket systemd-resolved.service systemd-timesyncd.service \
      systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket \
      getty@.service serial-getty@.service console-getty.service
