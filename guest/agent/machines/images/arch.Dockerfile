ARG IMAGE
FROM ${IMAGE}
ARG USER
RUN sed -i 's/^#DisableSandboxSyscalls/DisableSandboxSyscalls/' /etc/pacman.conf \
 && pacman -Syu --noconfirm --needed sudo \
 && pacman -Scc --noconfirm \
 && useradd --create-home --uid 1000 --groups wheel "$USER" \
 && echo "$USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/tug \
 && chmod 440 /etc/sudoers.d/tug \
 && systemctl mask systemd-networkd.service systemd-networkd.socket systemd-resolved.service systemd-timesyncd.service \
      systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket \
      getty@.service serial-getty@.service console-getty.service
