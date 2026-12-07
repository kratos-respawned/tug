# Linux GUI spikes: desktop VM frame rate, suspend and resume

Phase 0 items 1 and 4 of `research/linux-gui-plan.md`, measured on 2026-12-07 with the phase 1 helper itself (`Tug VM.app`, branch `feat/desktop-vm`), not a throwaway. M4 Pro, 12 CPUs, 24 GiB, macOS 27.0.1. Raw output is in `bench/results/linux-gui-spikes/`.

The numbers are rough. Other jobs were running VMs on this Mac the whole time: the load average was 19 to 21 during every measurement. The guest had 4 CPUs and 4 GiB, not the 6 CPUs the plan named, because the Mac was shared.

## How frames were counted

Inside the guest (Ubuntu 26.04.1 desktop, GNOME on Wayland, Mesa llvmpipe), the kernel's function tracer counted calls to `virtio_gpu_primary_plane_update`: one call per frame the compositor puts on the screen. Cursor-only moves do not count, idle counts zero. `fps.py` turns the timestamps into frames per second for each burst of activity. Host CPU is `top` on the `com.apple.Virtualization.VirtualMachine` process, in % of one core.

Resolution: the window on the test desk is at most 1280x770 points, so a 2880x1800 scanout was not possible. The guest's mode was set with `gdctl` instead, to the largest mode its virtio-gpu offered near Retina size, **2560x1600 at scale 2** (4.1 MP, 79% of 2880x1800), and to **1440x900 at scale 1**. The window scales the guest's frame to fit.

Actions, driven from the Mac side through the real window (Stage tools):
- Window drag: a terminal dragged by its header bar through ten points over 5 s.
- Overview: Activities clicked six times, one second apart.
- Video: a 1920x1080, 30 fps VP9 file (`ffmpeg testsrc2`) playing full screen in Firefox (`--kiosk`, `<video loop>`), 11 s.

## Results

| Action | 2560x1600 @2 | 1440x900 @1 |
|---|---|---|
| Window drag | **56 fps** (303 frames in 5.4 s, median frame 16.7 ms, 90th percentile 18.5 ms) | **55 fps** (301 in 5.4 s, 16.8 ms, 19.5 ms) |
| Host CPU during the drag | 134 to 166% | 71 to 112% |
| Overview open or close | 4 to 5 frames in 0.1 to 0.2 s per toggle | 4 frames per toggle |
| Host CPU, overview | 11 to 61% | 5 to 17% |
| 1080p30 video, full screen | **30.6 fps** (every source frame, median 33.4 ms) | **30 fps** (32.3 counted, median 33.2 ms) |
| Host CPU, video | 189 to 230% (guest: gnome-shell 145%, Firefox 127%) | 74 to 111% |

What it means:
- The plan's estimate (45 to 60 fps for normal use, 15 to 30 for full screen animation) held for drags: a window drag holds 55 fps at both sizes. By the plan's rule (Retina if a drag holds 45 fps) the default is **Sharp**, one guest pixel per screen pixel. The cost of Sharp is CPU, not smoothness: about 1.5 to 2 times the host CPU of the point resolution.
- The overview does not animate. It switches in 4 to 5 frames whatever the size, with little CPU. This looks like GNOME Shell skipping its animations on a software renderer; the cause is not checked. So "full screen animation" could not be measured with GNOME's own animations.
- 1080p30 video plays at full rate at both sizes, at about two host cores in Sharp mode.

## Suspend and resume (Phase 0 item 4)

Ubuntu 26.04.1 installed, GNOME session with a terminal open, 4 GiB guest, virtiofs `mac` share mounted at `/mnt/mac`, sound device present.

| | Result |
|---|---|
| Save (window close or `tug vm suspend`) | 0.8 to 2.6 s. `state.vzsave` 1.14 GB (Fedora 44 desktop: 0.91 GB). The process ends within 2 s of the click and no `com.apple.Virtualization.VirtualMachine` process stays. |
| Restore to a running desktop | 1.6 to 1.9 s (`tug vm start --headless`: "resumed in 1s 871ms"), same windows and terminal contents |
| Display | Back, and still follows the window size |
| Network | Back: `ssh` and `ping 1.1.1.1` work at once, same address |
| Sound | Back: `speaker-test -t sine -l 1` plays, no errors |
| virtiofs | Back: the mounted `/mnt/mac` lists the Mac's files after resume |
| Clipboard | **Not back.** The restore re-creates the SPICE console port, `spice-vdagentd` reconnects (systemd restarts it), but the session agent `spice-vdagent` exits and nothing starts it again. `systemctl --user start spice-vdagent` brings the clipboard back both ways. |
| Guest clock | **Behind by the time suspended, and it stays behind.** After 11 min 20 s suspended the guest was 686 s slow and still 687 s slow 70 s later. Ubuntu runs chrony with `makestep 1 3`, which steps the clock only in its first three updates, so after a resume it slews (hours for minutes of offset). `sudo systemctl restart chrony` corrected it to within 0.01 s in 10 s; `chronyc makestep` did not, because chrony had marked every source unusable after the jump. |
| A USB disk attached | **Restore fails.** A VM with the installer as USB mass storage passes `validateSaveRestoreSupport()` and saves, but its restore fails with "invalid argument" (`restore-probe.swift`: every other device class restores). The helper attaches the installer as a read-only virtio disk instead. |
| Display size changed between save and restore | Restores fine (probe: saved with a 1920x1200 scanout, restored with 2880x1200). |

Conclusion for the plan: suspend to disk works with sound and virtiofs attached, so the plan's fallback (keep the VM paused in memory) is not needed. Two guest-side gaps remain for the guest tools (phase 4): restart the clipboard agent after a resume, and step the clock after a resume (restart chrony or `chronyd -q`), told by a message over vsock.

## Machine boot (Phase 0 item 5)

Setup: a hand-started tugd from `feat/machines` with `TUG_HOME=~/.tug-machines` (4 CPUs, 8 GiB, subnet 192.168.249.0/24), kernel 6.18.66-tug and runc 1.6.0 from `integration/stable`. The Mac was shared with other VMs, load average 11 to 14.

Root filesystem: `ubuntu:24.04` plus `systemd systemd-sysv dbus sudo locales` (`--no-install-recommends`), built with the VM's Docker, exported with `docker export` inside the VM into `/data/tug/spike/rootfs` (150 MB, 7 s). The export keeps `/etc/hosts` and `/etc/resolv.conf` as plain empty files, so bind mounts onto them land on the file and not on a symlink into `/run`.

Bundle, written by hand and run with `runc --root /run/tug/spike run -d spike`:
- namespaces pid, ipc, uts, mount, cgroup, time; none for network, so the machine is on the VM's network
- cgroup `/machines/spike`, cgroup2 mounted read-write inside the cgroup namespace
- capabilities: systemd-nspawn's default list plus `CAP_IPC_LOCK`, minus `CAP_SYS_BOOT`. Missing on purpose: `CAP_NET_ADMIN`, `CAP_SYS_MODULE`, `CAP_SYS_TIME`, `CAP_SYS_BOOT`, `CAP_SYS_RAWIO`, `CAP_BPF`, `CAP_PERFMON`, `CAP_SYSLOG`, `CAP_MAC_*`
- `/proc`, a tmpfs `/dev` with runc's default devices, devpts, `/dev/shm`, mqueue, read-only sysfs, tmpfs `/run` and `/tmp`, `/Users` bound from the VM, the VM's `/etc/resolv.conf` read-only; runc's default masked and read-only paths
- environment `container=tug`, `/sbin/init` as the process

Result:

```
$ runc exec spike systemctl is-system-running
running
$ runc exec spike systemctl --failed --no-legend
$ runc exec spike systemd-detect-virt
container-other
$ runc exec spike systemd-analyze
Startup finished in 61ms (userspace)
$ runc exec spike journalctl -b -p warning
-- No entries --
$ runc exec spike ps -eo pid,rss,comm
    PID   RSS COMMAND
      1 10716 systemd
     21  6444 systemd-journal
     50  3172 dbus-daemon
     51  6044 systemd-logind
```

What systemd skips by itself, from the journal:
- `systemd-networkd`: `ConditionCapability=CAP_NET_ADMIN` (installed and enabled by hand to check)
- `systemd-timesyncd`: `ConditionVirtualization=!container`
- `systemd-udevd`: `ConditionPathIsReadWrite=/sys`
- `console-getty`, `getty@tty1`: no `/dev/console`, no `/dev/tty0`
- `systemd-binfmt`: `/proc/sys/fs/binfmt_misc` is not a mount point in the machine, so the VM's FEX registration is untouched
- `e2scrub_reap`: no `CAP_SYS_RAWIO`; `fstrim.timer`: container

What does need masking: `systemd-resolved` starts and listens on 127.0.0.53:53 and 127.0.0.54:53 (TCP and UDP) in the VM's shared network namespace. A second machine with it would collide, and the machine's DNS is the VM's resolver through the bound `/etc/resolv.conf` anyway. With `systemd-resolved` installed after the first boot, dbus also logged `Unknown username "systemd-resolve"` once, until the next start.

Kernel options: systemd complained about none. Checked in `guest/kernel/config-arm64`: `AUTOFS_FS`, `FHANDLE`, `TMPFS_XATTR`, `TMPFS_POSIX_ACL`, `CGROUP_PIDS`, `CGROUP_BPF`, `BPF_SYSCALL`, `USER_NS`, `TIME_NS`, `SECCOMP_FILTER`, `INOTIFY_USER`, `FANOTIFY`, `SIGNALFD`, `TIMERFD`, `INET_DIAG`, `SOCK_CGROUP_DATA` are on. No change to `guest/kernel/tug.fragment`.

Other findings for phase 2:
- runc 1.6.0 does not know the signal name `RTMIN+3` (`unknown signal "RTMIN+3"`). systemd's halt signal has to be sent as 37. With it, systemd stops its units and the container ends within a second, also without `CAP_SYS_BOOT`.
- `CONFIG_KEXEC_FILE=y` is on, and `kexec_file_load` needs only `CAP_SYS_BOOT` in the VM's user namespace, so a machine must not have `CAP_SYS_BOOT`. Shutdown does not need it.
- `runc exec` puts the new process in the cgroup it reads from `/proc/<init>/cgroup`, so whoever calls runc must be in the VM's cgroup namespace (the agent is).
- `docker export ... | docker run -i ...` from the Mac, a large stream in both directions through tugd at once, stalled every Docker call and held tugd at 200% CPU until the clients were killed. Likely the open stuck-relay issue in `PLAN.md`. Machine creation therefore keeps the export inside the VM.
- apt inside the machine works over the shared network with the VM's resolver.
- Phase 2 found that this namespace set is not enough: with CAP_SYS_ADMIN and no user namespace, root in the machine remounts `/proc/sys` read-write and sets `kernel.core_pattern`, which the kernel runs as the VM's root. Machines now also get a user namespace; see `bench/machines.md`.
