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

## wprs in Tug's guest (Phase 0 item 2)

2026-12-07, branch `feat/app-windows-guest`, a hand-started tugd with `TUG_HOME=~/.tug-app` (4 CPUs, 8 GiB), Mac load average 18. wprs at `12b864d` (2026-08-31 tree plus three later fixes).

Result: pass. wprs builds static for aarch64 musl unchanged, `wprsd` and `xwayland-xdg-shell` run in the VM's own root filesystem, and a Wayland and an X11 window both arrive at a second compositor through `wprsc`. The plan's fallback (smallvil and xwayland-satellite) is not needed.

Build, in a `rust:1.88-alpine` container in the VM, cargo registry and target in volumes:

```
apk add musl-dev libxkbcommon-dev libxkbcommon-static wayland-dev wayland-static pkgconf
PKG_CONFIG_ALL_STATIC=1 cargo build --release --target aarch64-unknown-linux-musl --bins
wprsc:              ELF 64-bit LSB executable, ARM aarch64, statically linked   5.8 MB
wprsd:              ELF 64-bit LSB executable, ARM aarch64, statically linked   6.6 MB
xwayland-xdg-shell: ELF 64-bit LSB executable, ARM aarch64, statically linked   7.4 MB
```

97 s with the crates downloaded. `--target` must be given: with `-C target-feature=+crt-static` in `RUSTFLAGS` and no target, cargo tries to build the proc macros static and stops.

Run: the binaries started from `/Users/...` (virtiofs) in the VM's root namespaces (`nsenter -t 1 -m -u -i -n -p` from a privileged container), with Alpine 3.25's `xwayland` and `xkeyboard-config` added to the live root by `apk --root /proc/1/root`. `wprsd --socket /run/tug-spike/wprs.sock` listens on `/run/tug-spike/wprs-0` and starts `xwayland-xdg-shell`, which starts Xwayland on `:100`.

One fix was needed: Alpine's Xwayland 24.1.15 aborts at start (`Couldn't open libEGL.so.1`, SIGABRT from libepoxy) because the root has no Mesa. `XWAYLAND_NO_GLAMOR=1` does not help; `-shm` does. Smithay's `XWayland::spawn` takes no extra arguments, so the spike put a two-line `Xwayland` wrapper (`exec /usr/bin/Xwayland -shm "$@"`) first in `PATH`. Then `GLX: no usable GL providers` is logged and Xwayland runs. GLX inside X11 apps is therefore off without Mesa in the VM root; X11 apps that want GL bring their own Mesa in their image and draw to shm.

Clients, from ordinary containers of a Debian 13 image with `foot`, `xterm`, `weston`:
- `foot -T spike-foot` with `/run/tug-spike` mounted and `WAYLAND_DISPLAY=/run/tug-spike/wprs-0`
- `xterm -T spike-xterm` with `/tmp/.X11-unix` mounted and `DISPLAY=:100`
- a third container ran `weston --backend=headless --debug` and `wprsc --socket /run/tug-spike/wprs.sock` against it

Weston's scene graph after 4 s (`weston-debug scene-graph`, PID 14 is wprsc):

```
View 0 (role xdg_toplevel, PID 14, surface ID 39, top-level window 'spike-xterm', ...)
View 1 (role wl_subsurface, PID 14, surface ID 54, sub-surface, ...)
...
View 6 (role xdg_toplevel, PID 14, surface ID 13, top-level window 'spike-foot' of foot, ...)
View 7 (role wl_subsurface, PID 14, surface ID 34, sub-surface, ...)
```

wprsc warned once that Weston has no primary selection manager, and foot that the compositor has no server-side cursors, toplevel icons or text input. None stopped a window.

Memory, resident, with both windows open: `wprsd` 12.0 MB, `xwayland-xdg-shell` 7.3 MB, Xwayland 46.3 MB (much of it shared libraries). A session without X11 clients does not need Xwayland running, so phase 3 starts it on the first X11 connection.

Root filesystem growth for `xwayland` and `xkeyboard-config` with their dependencies, measured in phase 3.

## App window frames: host cost and the shared memory route (Phase 5)

2026-12-08, branch `perf/app-window-frames`, a hand-started tugd with `TUG_HOME=~/.tug-frames` (4 CPUs, 8 GiB). M4 Pro, 120 Hz display, macOS 27. Other jobs ran VMs on the Mac throughout; the load average is given with each number. `tug-gui-bench` at 1200x800 points, scale 2. CPU is % of one core over 20 s after 8 s of warm-up: the host is `tugapp`'s user plus system time from `ps`, the compositor is `utime + stime` from `/proc` in the VM. Raw output and scripts are in `bench/results/app-window-frames/`.

### Step 1: what the host spent its time on, over vsock

Time Profiler (`xctrace`, 8 s, 200x200 square at 120 fps), before the changes: 1,542 samples on a CPU, 13% of a core on the reading thread and 6% on the main thread. LZ4 decoding was 763 of them, half of everything: Compression's `lz4_decode` copies a long repeat of one 4-byte pixel a few bytes at a time, 0.4 to 0.9 ms for a flat 400x400 square. Next came catching up the back buffer (copying the previous frame's square from the other `IOSurface`, then painting the same square over it), a new zero-filled `Data` for every message plus a second copy of the pixels out of it, and on the main thread Core Animation parsing the surface's colour space property list on every commit.

Changes:
- One reused receive buffer; the frame's pixels are a slice of it, not a copy.
- An LZ4 block decoder of Tug's own (`TugWire`, 100 lines): on a flat 400x400 square 0.009 ms against Compression's 0.41 ms, on 1200x800 stripes 0.19 against 0.58 ms, on 85 frames captured from `foot` scrolling `find /usr` (5.1 MB a frame, 240 KB packed) 0.38 against 0.33 ms. A test damages blocks at random and checks nothing is written past the frame; clean under the address sanitizer.
- A frame of whole rows decodes straight into the `IOSurface`.
- The back buffer catches up only the stale rectangles the new frame does not paint over.
- The colour space is attached by name; layer properties are set only when they change.
- Compositor: after a frame that LZ4 does not shrink by an eighth, the next 30 go raw without trying; compression goes into a buffer kept between frames instead of a zero-filled one each time; the alpha byte of an opaque layer is set in the same pass as the copy.

| Case (120 Hz) | Before: fps, host, compositor | After | Load |
|---|---|---|---|
| 200x200 square | 119.4, 32.1%, 9.2% | 119.8, 10.2%, 3.1% (another run 9.4%, 5.9%) | 18 to 23 |
| Full window, compressible | 65.7, 32.9%, 24.2% | 119.7, 22.6%, 21.6% (another run 19.4%, 22.2%) | 10 to 20 |
| Full window, noise | 40.0, 28.6%, 55.7% | 53.8, 32.2%, 66.1% | 14 to 20 |

The square now costs the host 10% of a core at 120 frames per second, so about 5% at 60, and the compositor 3 to 6%. Noise, which no compression shrinks, is bound by the connection: 15.4 MB a frame, the host's system time alone is 27 to 29% of a core reading it.

### Step 2: the spike, DAX share against host memory

Route A was tried for real: tugd adds a virtio-fs device `frames` with a 1 GiB DAX window (`krun_add_virtiofs2`), the VM mounts it with `dax=always`, and a program in the VM maps a 30.7 MB file there (two 1200x800 at 2x buffers) and fills one buffer with new noise 60 times a second, every 4 KiB page stamped with the frame number. A program on the Mac maps the same file and copies the finished buffer out 60 times a second, checking every page's stamp.

- It works on the pinned libkrun as is: 36,000 frames in 600 s at 60.0 fps, the Mac reader saw no stale page in 35,700 frames, and it cost the Mac reader 2.9 to 3.6% of a core to copy 15.4 MB a frame. The writer in the VM used 29 to 35% of a core, nearly all of it making noise.
- Disk writes. `fs_usage` needs root, which this job may not use, so writes were measured as the internal disk's `Bytes (Write)` counter (`ioreg`, `IOBlockStorageDriver`) every 10 s, and per page with `mincore()` on the Mac, which tells whether macOS still counts each page of the file as modified, that is, not yet written. Route B's memory was stood in for by the same writer on the VM's `/dev/shm`: guest memory, no file, the same CPU. Three rounds of 180 s each, back to back:

| Round | A, DAX file: median disk writes | B, memory: median | Load |
|---|---|---|---|
| 1 | 4.51 MB/s | 4.19 MB/s | 4.7, 4.9 |
| 2 | 4.66 MB/s | 4.63 MB/s | 4.3, 4.9 |
| 3 | 5.51 MB/s | 7.25 MB/s | 4.9, 5.1 |
| 10 min of A alone | 3.55 MB/s (mean 5.5) | | 3.7 to 5.6 |

  The whole disk moves 2 to 65 MB/s in 10 s steps because of the other jobs, and A is not above B in any round (+0.3, +0.04 and -1.7 MB/s). The page probe is sharper: while the writer runs, all 1,875 pages (16 KiB) of the file stay modified in 25 probes over 50 s. A page macOS wrote back would turn clean and stay clean, because the guest writes through the hypervisor's mapping and never faults on the Mac side. So macOS does not write the file while video plays. After the Mac reader unmapped it, 339 pages (5.4 MB) turned clean within about a minute, one more in the next minute: a write when a mapping goes, at most the file's size once, not a stream.
- Tug's virtio-fs patches: 0010 and 0022 decide whether the guest keeps a file's page cache, which DAX does not use. 0016 to 0019 and 0023 to 0024 change lookups, creates, attributes and owners; a canvas file is created once per window size and then only mapped. 0020 closes released files on another thread, and `setupmapping` opens the inode itself, so a late close does not touch a mapping. None of them reads or writes a DAX range. The frames share is not watched for Mac changes, so no event drops a mapping. One upstream gap was found while reading: `setupmapping` keeps one host mapping per guest address and forgets the old one when the guest maps the same range again without removing it first, which a read-then-write upgrade of a range does; canvases are written first, and the check below found no leftover mapping.

Choice: **route A**. Frames add no disk writes that either measure can see: the whole disk moved no more with the file than with memory, tugd's own write counter stayed at 0, and no page of the file was written back while frames streamed. The whole-disk counter itself never fell under 1 MB/s because of the other jobs, so the 1 MB/s bound rests on the page probe and tugd's counter. Route A needs no libkrun change to work, and it keeps no Mac process in the middle. Route B would add a libkrun memory window, `IOSurface` handover by Mach port (`bootstrap_check_in` of a per-tugd service works unprivileged, checked) and its own release protocol, for a copy on the Mac that costs 3% of a core at 60 fps. What B would have bought is isolation on the Mac between processes of the same user; see the security check below.

### Step 3: what was built

- tugd makes the frames folder (`tug-frames` in the user's temporary folder, `tug-frames-<name>` for a `TUG_HOME` tugd) and adds it to the VM as the virtio-fs device `frames` with a 1 GiB DAX window. Boot mounts it at `/run/tug/frames` with `dax=always` and mode 700, after the `/run/tug` tmpfs; when the mount fails the folder is removed and nothing else changes.
- `hello` carries `sharedFrames` both ways (docs/window-protocol.md). With both sides agreeing, the compositor paints each window into a canvas file `<session>-<surface>-<width>x<height>` there and sends `frame` with encoding 2: rectangles and no pixels. It makes a new file per size, removes it when the window goes, and leaves a canvas alone between a shared frame and the host's `frame_done`.
- The window host maps the canvas and copies a frame's rectangles from it into its `IOSurface` on the GPU before it counts the frame as shown. A guest that cannot write a canvas, or a host without the folder, sends and takes pixels in the message as before.
- Drawing got cheaper on both sides regardless of the route (step 1). The reading thread keeps its default class: raising it bought nothing in the rounds below.

### Gate

Same VM and build as above, `gate.py` and `gate_rounds.sh` in `bench/results/app-window-frames/scripts/`, raw output in `gate/`. fps, host % of a core, compositor %, 1-minute load.

| Case (120 Hz) | Over vsock, step 1 | Shared frames, 3 rounds | Load |
|---|---|---|---|
| Full window, noise 1200x800 | 53.8, 32.2%, 66.1% | 119.3 / 87.8 / 116.1, host 10.4 to 12.1%, compositor 5.8 to 6.3% | 3.2 to 4.7 |
| Noise 1440x900 (2880x1800 px) | | 71.2 / 87.4 / 114.4, host 8.2 to 11.7%, compositor 5.4 to 6.0% | 3.3 to 4.8 |
| 200x200 square | 119.8, 10.2%, 3.1% | 120.2 / 120.1 / 120.4, host 13.9 to 14.1%, compositor 6.5 to 6.6% | 3.3 to 4.3 |
| Full window, compressible | 119.7, 22.6%, 21.6% | 88.7 / 103.3 / 110.4, host 11.6 to 13.4%, compositor 19.1 to 20.4% | 3.9 to 4.8 |

- Noise, which was bound by the connection at 15.4 MB a frame, now runs at 115 to 119 fps in the later runs for 12% of a host core and 6% in the compositor, against 54 fps for 32% and 66%.
- Fallback: with the Mac folder renamed or the guest share unmounted, compressible frames ran at 120.4 fps, host 20.5%, compositor 21.5%, and no canvas file was made.
- Video: mpv playing a generated 60 fps video with grain at 1200x800 points, 60.1 to 60.2 fps for 6 to 7% of a host core and 3.6 to 4.1% in the compositor.
- Idle `foot`: 0 fps, 0.0% on both sides. Typing 200 keys: all arrived in order, key to frame median 3.05 ms, p95 4.01 ms.
- Resize, popups, clipboard both ways, a `kill -9` of the window host and reattach, and five resizes under `lsof`: all as before, one canvas file mapped per live session, none left after stop.
- Memory, three rounds each: tugd's footprint 488 to 492 MB without the share, 505 to 508 MB with it; the VM used 256 to 262 MiB without and 271 to 279 MiB with.

After merging `integration/stable` (text input, drag and drop, the clipboard's other types, the session cgroup check, `/run/tug` on its own tmpfs), one `foot` window each way: 50 keys typed in order and the frames counter at 11, 49, 50 through the shared path with canvas `s1-1-1392x988`, the same through the fallback with no canvas file; with no session open the VM idle-stopped after 60 s with no canvas file and no window host left. `swift test`, the compositor's tests, clippy and the agent's tests pass, and `fresh.sh` gave 68 passes and 0 failures.

### Security check

The canvases are every window's pixels, so nothing but tugd, the window host and the compositor may reach them.

- On the Mac the folder is in the user's private temporary folder (mode 700), outside `/Users`, the only folder Tug shares with the VM, so no container or machine can mount it: `-v /var/folders:/x` is refused by tugd. Any process of the same Mac user can read it, as it can read that user's other files; keeping canvases from those processes would have needed route B.
- In the VM the share is mounted at `/run/tug/frames`, mode 700, root's. tugd refuses `-v /run/tug/frames:/x`, labelled `tug.gui=true` or not. The share is its own file system, so `tug-runc` now counts its device with the `/run/tug` tmpfs: a local volume bound to `/run/tug/frames` was let through before and is refused now, labelled or not. A container binding `/` recursively finds `/run/tug` masked and no `frames` below it, and a plain container has no `/run/tug/frames` and no frames mount.
