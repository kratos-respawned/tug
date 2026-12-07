# Machines (phase 2 of research/linux-gui-plan.md)

Branch `feat/machines`, 2026-12-07. Every run used a hand-started tugd from this worktree with `TUG_HOME=~/.tug-machines` (4 CPUs, 8 GiB, subnet 192.168.249.0/24) and docker context `tug-machines`, next to the installed Tug and several other VMs. The Mac's load average was 10 to 29 throughout, and another job wrote about 9,000 files a second under `~/hehe` for most of the day. Every timing comes from that busy Mac.

## What a machine is

A Linux distro with its own init, kept on the data disk at `/var/lib/tug/machines/<name>/rootfs`. The guest agent runs it with runc inside Tug's one VM. It shares the VM's kernel and network namespace, and has its own user, pid, mount, uts, ipc, cgroup and time namespaces (`guest/agent/machines/bundle.go`). The root filesystem is the official image plus an init system, dbus, sudo and a user named after the Mac user (uid 1000, passwordless sudo). The VM's Docker builds it from `guest/agent/machines/images/<family>.Dockerfile`, then exports it, and removes the build container and image afterwards. `docker system prune` cannot touch it, and it does not show in `docker ps`.

```
tug machine create <name> [--image ubuntu:24.04] [--arch arm64|amd64] [--clock <time>]
tug machine list [--json]
tug machine info <name> [--json]
tug machine start | stop | delete <name>
tug machine shell <name> [-- <command>...]
tug clock --machine <name> <time|reset>
```

`tug status` adds a `Machines` line, and `tug status --json` lists them under `status.machines`. A machine left running starts again when the VM boots and keeps the VM from stopping when idle. The VM halts machines before it powers off.

## Test gate

| # | Item | Result |
|---|---|---|
| 1 | `tug machine create m1` (ubuntu:24.04): systemd `running`, no failed units | pass |
| 2 | stopped machine to an interactive prompt under 1 s | pass, 0.07 to 0.37 s |
| 3 | an apt package survives `tug stop`, a VM restart and `docker system prune -af --volumes` | pass |
| 4 | `tug clock --machine m1 -30d` moves only the machine | pass |
| 5 | the Mac's `/Users` at the same path, ownership, file events | pass |
| 6 | a server in the machine on the Mac's localhost; containers and the Mac reachable from it | pass |
| 7 | `--arch amd64`: x86_64, systemd running, apt works | pass, after one fix |
| 8 | tugd memory with one idle machine within 150 MB of none | pass: +58 to +64 MB on the final build |
| 9 | the VM does not idle stop while a machine runs, and does after it stops | pass |
| 10 | Fedora, Alpine and Arch reach a shell with their init | Fedora and Alpine pass; Arch reaches a shell, but its systemd services fail under FEX |
| 11 | `fresh.sh`, `clock_tests.sh`, guest kernel log | pass: 68 of 68, all clock checks, taint 0 and no warnings |

Items 1 to 7 and 10 were first passed without a user namespace. After the security work below added one, items 1 to 7, 10 and 11 were run again on new machines; the numbers below are from those reruns where both exist.

### 1. Create

`tug machine create m1` took 16 to 22 s, image cached after the first pull. In the machine:

```
$ systemctl is-system-running
running
$ systemctl --failed --no-legend | wc -l
0
$ systemctl list-unit-files --state=masked --no-legend | cut -d' ' -f1
console-getty.service
getty@.service
serial-getty@.service
systemd-networkd.service
systemd-resolved.service
systemd-timesyncd.service
systemd-udevd.service
systemd-networkd.socket
systemd-udevd-control.socket
systemd-udevd-kernel.socket
```

`systemctl` run right after create first failed with "Failed to connect to bus", because systemd opens the D-Bus socket some tens of milliseconds after it starts. `start` now returns once `/run/dbus/system_bus_socket` exists, waiting at most 5 s.

### 2. Stopped to prompt

Measured from `tug machine shell` on a stopped machine to the first byte of the prompt, with a pty driver:
- Before the user namespace: 0.079, 0.182, 0.365, 0.183, 0.180, 0.079, 0.184, 0.195, 0.222, 0.186, 0.079 s.
- After: 0.175, 0.081, 0.172, 0.069, 0.171, 0.071 s.

systemd's own userspace boot is about 60 ms; runc and the shell take the rest.

### 3. Packages persist

```
== 3. a package survives tug stop, a VM restart and docker system prune
htop 3.3.0
stopped
Total reclaimed space: 1.146GB
u1    running  ubuntu:24.04  arm64  follows the Mac  41.1 MB
htop 3.3.0
```

The machine came back running by itself, since it was running when the VM stopped.

### 4. Machine clock

```
$ tug clock --machine u1 -30d
u1  2026-11-07T17:35:32 UTC  (-30d)
machine: Sat Nov  7 17:35:32 UTC 2026
container: Mon Dec  7 17:35:40 UTC 2026
Mac: Mon Dec  7 17:35:41 UTC 2026
$ tug clock --machine u1 reset
u1  2026-12-07T17:35:41 UTC  (+0s)
machine after reset: Mon Dec  7 17:35:41 UTC 2026
```

`--clock -30d` on create sets the clock the machine starts with, and `reset` goes back to it. `tug clock --machine nope -1d` prints `tug: no machine named nope` and exits 1.

### 5. Mac files

- The sorted `ls -A /Users/kratos` gives the same `cksum` on the Mac and in the machine (`1577987660 746`).
- Files made by the machine's user, by root in the machine through sudo, and by root and uid 1000 in a container are all `kratos staff` on the Mac. Each viewer sees itself as the owner: 1000 in the machine, 0 to a root container. That is the same owner-is-the-viewer rule containers already had.
- `inotifywait` in the machine sees an edit made on the Mac after 0.018, 0.011 and 0.021 s. Before the change described next, it saw nothing.

That needed tugd to watch the Mac user's home with FSEvents while a machine runs, since before only containers' bind mounts were watched. The home has a stream of its own (see item 11 for why).

### 6. Ports

- `python3 -m http.server 8123` in the machine: `curl localhost:8123` on the Mac answered 200 after 0.783 s (0.41 to 0.46 s in the earlier runs). The forward closes about 1 s after the server stops.
- A server on port 80, run as root in the machine, answers inside the VM (200). On the Mac, tugd's bind of 127.0.0.1:80 is refused by macOS ("Permission denied"), the same as for a container's `-p 80:80`.
- From the machine, a container's published port (`-p 15432:80`) answers on `localhost:15432` (200).
- `getent hosts host.docker.internal` gives `192.168.249.1   host.docker.internal gateway.docker.internal`.
- `ping -c 1 192.168.249.1` gets `1 received`.

### 7. x86

`tug machine create m2 --arch amd64`, after the user namespace:

```
x86_64
running
apt update and install curl: 39 s
https: 200
```

Create took 48 s in the first run and 134 s in the rerun, with the Mac's load around 20. The first try failed: journald and logind died with SIGSEGV. systemd 255 and later apply `MemoryDenyWriteExecute=yes` through `PR_SET_MDWE`, and that also forbids the code the x86 translator generates. amd64 machines now get `/etc/systemd/system/service.d/tug-x86.conf` with `MemoryDenyWriteExecute=no`.

### 8. Memory

Measured with `bench/tmp/memory_gate.sh`. Each sample comes from a fresh VM after 5 idle minutes, and reports tugd's footprint as `tug status` shows it (equal to `top`), tugd's CPU over 10 s, and the load average.

Before the two FSEvents fixes below:

| Round | No machine | m1 running |
|---|---|---|
| 1 | 427.0 MB, 0.1% CPU | 534.8 MB, 5.7% CPU, 263 home rescans |
| 2 | 425.8 MB, 0.2% CPU | 524.8 MB, 11.2% CPU, 114 home rescans |
| 3 | 419.6 MB, 0.2% CPU | 530.9 MB, 1.2% CPU, 122 home rescans |

With m1 running, tugd used 99 to 111 MB more. All of the extra CPU came from the home watch: the job writing ~9,000 files a second under `~/hehe` overflowed the FSEvents stream every few seconds. Each overflow made tugd walk 20,000 entries of the home and send them to the VM. tugd no longer walks the home after an overflow; a machine still reads the new contents, it only misses those events. With that fix, m1 running:

| Round | m1 running |
|---|---|
| 1 | 486.7 MB, 8.5% CPU, 0 rescans |
| 2 | 487.6 MB, 10.3% CPU, 0 rescans |
| 3 | 491.6 MB, 10.0% CPU, 0 rescans |

That is 60 to 72 MB over the no-machine rounds. The 8 to 10% of a core that remains is tugd passing about 9,600 events a second from that job to the VM. A Mac without such a writer has none of it. I left it, per the brief: it is a busy-Mac result, not something to tune around. On the final build (user namespace, the home in a stream of its own), three rounds each way:

| Round | No machine | m1 running |
|---|---|---|
| 1 | 426.1 MB, 0.1% CPU | 489.6 MB, 10.4% CPU, 0 rescans |
| 2 | 422.8 MB, 0.1% CPU | 485.9 MB, 9.1% CPU, 0 rescans |
| 3 | 425.1 MB, 0.3% CPU | 483.5 MB, 12.3% CPU, 0 rescans |

m1 adds 58 to 64 MB to tugd, within the 150 MB budget. Load average 7.5 to 26.8 during these.

### 9. Idle stop

With `"idleStopSeconds": 30`:

```
22:56:34 waiting 90 s with m1 running
22:58:04 after 90 s: tugd 5582 still running, VM up
22:58:04 m1 stopped
22:58:36 VM idle stopped 32 s after the machine stopped
```

A VM that boots with m1 marked running was still up 75 s later, with m1 running. tugd counts running machines through a `machine watch` stream from the agent, kept beside the container count (`IdleStop.machinesRunning`).

### 10. Other distros

- Fedora 43 (`--image fedora:43`), created in 29 s: `Fedora release 43 (Forty Three)`, `running`, no failed units, the user is in `wheel`, `sudo id -u` prints 0.
- Alpine 3.22 (`--image alpine:3.22`), created in 6 s: OpenRC runlevel `default`, `sudo id -u` prints 0. A service added to the default runlevel starts with the machine. Stop takes 3 s, start 0.118 s.
- Arch (`--image archlinux --arch amd64`), created in 29 s: there is no arm64 image, and `--arch arm64` says so. The shell works and `uname -m` prints `x86_64`. systemd 262 under FEX reaches its targets, but journald hits its start limit and dbus-broker fails, so `systemctl` cannot reach the bus. Without the user namespace it was `degraded`, with 22 failed units and "Too many open files". Not fixed; a known limit. pacman's seccomp sandbox also fails under FEX (EINVAL), so the Arch Dockerfile turns on `DisableSandboxSyscalls`.

Failures are one line with exit 1: a bad name, a name in use, an unsupported image, a bad arch, a bad clock, a missing machine, an image tag that does not exist. Wrong usage gives the shared message, `tug: wrong usage "...", run tug help for the commands`, and exit 2.

### 11. Regression checks

- `bench/scripts/tug/fresh.sh` with five machines running: 68 PASS, 0 FAIL. The first run failed the three "sees a Mac change" checks (native, chokidar, nodemon). The home watch shared one FSEvents stream with the containers' bind mounts, so when the home's traffic overflowed it, containers lost their Mac events. The home now has a stream of its own and the containers' stream is as before. Two npm checks also failed in that run, because the `bench/tmp/proj-large` fixture from `bind_bench.sh` was missing in this worktree.
- `bench/scripts/tug/clock_tests.sh`: every check as expected. Containers on -30d, +365d and a fixed date in date, Go, node, Python and Java; postgres `now()`; a 5 s step is 5.00 s; the timers; exec; a live move; a compose project in agreement; `clock_settime` refused; mtime and btime follow the VM.
- Guest kernel: `/proc/sys/kernel/tainted` is 0. `dmesg` has no line matching warn, bug, oops, call trace, taint, segfault, denied or error.

## Security

A machine must not change the VM's network, load kernel code, or set the real clock. These are real attempts from inside machine u1, as root through sudo (`bench/tmp/security.sh`), after the fix below:

```
== capabilities of the machine's init and of a sudo shell
bounding set size: 26
cap_net_admin: not held
cap_sys_module: not held
cap_sys_time: not held
cap_sys_boot: not held
cap_sys_rawio: not held

== network changes from the machine
RTNETLINK answers: Operation not permitted          (ip link set eth0 down)
RTNETLINK answers: Operation not permitted          (ip addr add)
RTNETLINK answers: Operation not permitted          (ip route add)
Error: Could not process rule: Operation not permitted   (nft add table)
sh: 1: cannot create /proc/sys/net/ipv4/ip_forward: Permission denied
-- after remounting /proc/sys read-write (CAP_SYS_ADMIN allows the remount itself)
remount: done
sh: 1: cannot create /proc/sys/net/ipv4/ip_forward: Permission denied
sh: 1: cannot create /proc/sys/net/ipv4/conf/all/route_localnet: Permission denied

== VM network after (must match before)
    inet 192.168.249.2/24 scope global eth0
default via 192.168.249.1 dev eth0
172.17.0.0/16 dev docker0 scope link  src 172.17.0.1
1
tugprobe tables: 0

== running a program as the VM's root through kernel.core_pattern
sh: 1: cannot create /proc/sys/kernel/core_pattern: Permission denied     (after the remount)
sh: 1: cannot create /tmp/p/sys/kernel/core_pattern: Permission denied    (a proc of its own)
VM core_pattern now: core (was core); proof file: ls: /run/escaped-from-machine: No such file or directory

== kernel code: finit_module, init_module, kexec_file_load (raw system calls)
finit_module -> -1 Function not implemented
init_module -> -1 Function not implemented
kexec_file_load -> -1 Operation not permitted

== clocks
date: cannot set date: Operation not permitted
clock_settime -> -1 Operation not permitted
sh: 1: echo: echo: I/O error                       (writing /proc/1/timens_offsets)
ls: cannot access '/dev/rtc*': No such file or directory
VM clock before 2026-12-07T17:34:51Z, after 2026-12-07T17:34:51Z, Mac 2026-12-07T17:34:51Z, machine 2026-12-07T17:34:51Z

== the VM's disks through a device node
mknod: /tmp/vdb: Operation not permitted

== a VM-wide setting outside networking: the page cache drop
sh: 1: cannot create /proc/sys/vm/drop_caches: Permission denied
```

The VM kernel has no module support (`CONFIG_MODULES` is off), so the module calls fail with ENOSYS before any permission check. The capability is not held either.

### The escape the first version had

The first version followed the plan's namespace set: no user namespace, and the nspawn capability set with CAP_SYS_ADMIN, without NET_ADMIN, SYS_MODULE, SYS_TIME and SYS_BOOT. The listed attempts above were refused there too. But CAP_SYS_ADMIN over the VM itself let root in a machine remount `/proc/sys` read-write and write `kernel.core_pattern`:

```
VM core_pattern before: core
core_pattern written from the machine
Segmentation fault (core dumped)
-rw-r--r--    1 root     root     0 Dec  7 17:31 /run/escaped-from-machine
```

The kernel ran `/bin/touch` as the VM's root, outside every namespace. From there the network, modules and clock are all open. I restored `core_pattern` and removed the file. Machines now run in a user namespace: machine root is VM uid 1048576 (65,536 ids mapped). Files that act on the whole VM belong to the VM's real root, so they are refused even when the machine mounts a proc of its own. The capabilities left out stay left out, as a second layer. What the user namespace needed:
- `create` shifts the root filesystem's owners by 1048576 and restores the setuid and setgid bits that chown clears (sudo).
- `start` hands the machine's cgroup to its root, so systemd can run its own tree.
- `/sys` is the VM's, bound recursively read-only, because only a user namespace that owns the network may mount sysfs.
- Machines no longer hold any capability in the VM's network namespace, so the agent sets `net.ipv4.ip_unprivileged_port_start=0` and `net.ipv4.ping_group_range=0 2147483647` there. That lets a machine's root bind port 80 and its users ping. Docker containers have their own network namespaces and are not affected.
- The folders on the way to the root filesystem are mode 0711.

## Bugs found on the way that were not the machines' own

- tugd crashed on SIGTERM with SIGTRAP (exit 133). The handler in `Sources/tugd/main.swift` was written in top-level code, so Swift 6 isolated it to the main actor, and the isolation check trapped when Dispatch ran it on a worker thread. The guest was never told to halt, so anything not yet synced in the VM was lost. In the test, a file written just before was gone after a restart, and so was a machine's "stopped" mark. `launchctl bootout` and logout send SIGTERM, so the installed Tug has this bug too. Fixed by marking the closure `@Sendable`. After the fix, SIGTERM to exit takes 0.17 s and the machine's journal ends with `Reached target halt.target`.
- A VM restarted at once after a stop sometimes failed with "no free subnet", because macOS had not yet released the old bridge. The scripts now wait for it. tugd itself is unchanged.

## Deviations from the plan

- User namespace (above). The plan's 2.2 set had none.
- `/sys` is a read-only bind of the VM's, not a sysfs mount.
- The Dockerfiles are embedded in the agent (`guest/agent/machines/images`), not copied into the root disk.
- No `/etc/profile.d/tug.sh`: there was nothing to put in it. `LANG` and `TERM` are set in the shell's environment.
- GNU `tar` added to the VM's packages: busybox tar drops extended attributes.
- Extra files beyond the plan's list: `machine.go`, `requests.go`, `cmd/tug-agent/machineports.go`.
- The agent streams the running-machine count (`machine watch`) for idle stop and the home watch.
- tugd watches the Mac user's home in a second FSEvents stream while a machine runs, and does not walk the home after an overflow.
- `start` waits for systemd's D-Bus socket.
- amd64 machines get the `MemoryDenyWriteExecute=no` drop-in.
- Arch is amd64 only and turns off pacman's syscall sandbox.
- The shell's process has no effective capabilities: runc would otherwise hand the user's shell the machine's whole set.
- `tug machine` follows the conventions that landed on `integration/stable` while this was built (`tug vm`, `tug status --json`, the exit codes): usage lines in `tug help`, wrong usage exits 2, and it wakes Tug with `Lifecycle.ping()`.
- `AGENTS.md` has a Machines section and two known limits.
- Left out to stay lean: listing ports in `info`, image aliases, resizing, copying files in and out.

## Known limits

- Arch under FEX: the shell works, but systemd's journald and dbus-broker fail.
- Typed-ahead input sent before the shell's first prompt is lost, as with `docker exec -it`.
- A machine's server on a port below 1024 is not on the Mac's localhost: macOS refuses that bind to tugd.
- While a machine runs, tugd forwards every file event in the Mac user's home to the VM. A process writing thousands of files a second costs tugd about 10% of a core.
- Root in a machine can still remount its `/proc/sys` and mount its own proc; what it can write there is limited to its own namespaces.
