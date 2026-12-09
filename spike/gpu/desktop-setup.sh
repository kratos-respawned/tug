#!/bin/sh
# Run once as root in the Fedora desktop guest after first-boot setup, from the spike share:
#   sudo mount -t virtiofs users /mnt && sudo sh /mnt/desktop-setup.sh
# Grows the root to the disk, opens ssh for the spike's key, adds the spike's kernel arguments and the test tools.
set -eux
share=/mnt
btrfs filesystem resize max /
install -d -m 700 -o tug -g tug /home/tug/.ssh
install -m 600 -o tug -g tug "$share/ssh-key.pub" /home/tug/.ssh/authorized_keys
restorecon -R /home/tug/.ssh
echo 'tug ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/tug
systemctl enable --now sshd
# The console on libkrun's virtio console, and free pages given back in 128 KiB blocks as in tugd.
grubby --update-kernel=ALL --args="console=hvc0 page_reporting.page_reporting_order=5"
sed -i "s|^GRUB_CMDLINE_LINUX_DEFAULT=\"|&console=hvc0 page_reporting.page_reporting_order=5 |" /etc/default/grub
dnf -y upgrade --refresh
dnf -y install glmark2 vkmark mesa-demos vulkan-tools
echo done > "$share/setup-done"
