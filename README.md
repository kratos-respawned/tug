<div align="center">

<img src="docs/icon.png" width="128" alt="Tug icon">

# Tug

**Linux on a Mac. A Docker engine that answers in a tenth of a second and holds nothing while you're away,<br>containers that live on their own clocks, and Linux games drawn on the Mac's GPU.**

<img src="https://img.shields.io/badge/-0.12%20s%20docker%20run-F54900?style=flat-square&labelColor=0C0A09&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSIyIiBzdHJva2UtbGluZWpvaW49InJvdW5kIiBzdHJva2UtbGluZWNhcD0icm91bmQiPjxwYXRoIGQ9Ik0xMyAyIDQgMTRoN2wtMSA4IDktMTJoLTd6IiBmaWxsPSJ3aGl0ZSIvPjwvc3ZnPg%3D%3D&logoColor=white" align="middle" alt="0.12 s docker run">
<img src="https://img.shields.io/badge/-0%20MB%20when%20idle-F54900?style=flat-square&labelColor=0C0A09&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSIyIiBzdHJva2UtbGluZWpvaW49InJvdW5kIiBzdHJva2UtbGluZWNhcD0icm91bmQiPjxwYXRoIGQ9Ik0yMCAxNC41QTggOCAwIDEgMSA5LjUgNGE2LjUgNi41IDAgMCAwIDEwLjUgMTAuNXoiLz48L3N2Zz4%3D&logoColor=white" align="middle" alt="0 MB when idle">
<img src="https://img.shields.io/badge/-460%20MB%20running-F54900?style=flat-square&labelColor=0C0A09&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSIyIiBzdHJva2UtbGluZWpvaW49InJvdW5kIiBzdHJva2UtbGluZWNhcD0icm91bmQiPjxwYXRoIGQ9Ik0xMiAyIDMgN3YxMGw5IDUgOS01Vjd6Ii8%2BPHBhdGggZD0iTTMgN2w5IDUgOS01TTEyIDEydjEwIi8%2BPC9zdmc%2B&logoColor=white" align="middle" alt="460 MB running">
<img src="https://img.shields.io/badge/-a%20clock%20per%20container-F54900?style=flat-square&labelColor=0C0A09&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSIyIiBzdHJva2UtbGluZWpvaW49InJvdW5kIiBzdHJva2UtbGluZWNhcD0icm91bmQiPjxjaXJjbGUgY3g9IjEyIiBjeT0iMTIiIHI9IjkiLz48cGF0aCBkPSJNMTIgN3Y1bDMgMiIvPjwvc3ZnPg%3D%3D&logoColor=white" align="middle" alt="a clock per container">
<img src="https://img.shields.io/badge/-Vulkan%201.4%20on%20Metal-F54900?style=flat-square&labelColor=0C0A09&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAyNCAyNCIgZmlsbD0ibm9uZSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSIyIiBzdHJva2UtbGluZWpvaW49InJvdW5kIiBzdHJva2UtbGluZWNhcD0icm91bmQiPjxyZWN0IHg9IjYiIHk9IjYiIHdpZHRoPSIxMiIgaGVpZ2h0PSIxMiIgcng9IjEiLz48cGF0aCBkPSJNOSAydjRNMTUgMnY0TTkgMTh2NE0xNSAxOHY0TTIgOWg0TTIgMTVoNE0xOCA5aDRNMTggMTVoNCIvPjwvc3ZnPg%3D%3D&logoColor=white" align="middle" alt="Vulkan 1.4 on Metal">

<br><br>

<img src="docs/tug.svg" width="375" alt="A tugboat towing a barge of containers">

</div>

## What it is

- **Docker.** A small Linux VM runs stock dockerd, so the `docker` command, compose and buildx work as with any Docker engine. Tug starts the VM when a Docker command needs it and stops it when nothing has used it for a minute. A container, or every container of a compose project, can have its own clock, and changing the Mac's clock never breaks the VM.
- **Machines.** `tug machine create dev --image ubuntu:24.04` gives a full distro with systemd, a sudo user named after you and packages that stay. It starts in under a second and shares Tug's one VM and kernel with the containers, so it costs almost no memory of its own.
- **Linux apps as Mac windows.** `sudo apt install gimp` in a machine and `GIMP.app` appears in `~/Applications/Tug Apps`. Spotlight, Launchpad and the Dock find it, and it opens as a Mac window with its own Dock icon, menu bar name, clipboard, sound and drag and drop. No Linux desktop in sight.
- **Desktop VMs.** `tug vm create --iso` installs a Linux distribution and shows it in a Mac window, with suspend to disk, a shared home folder, clipboard and Rosetta.
- **Linux on the GPU (spike).** A Linux guest gets Vulkan 1.4 and OpenGL 3.3 on the Mac's GPU through virtio-gpu Venus. A stock Fedora 44 GNOME desktop runs on it, Firefox uses hardware WebRender, and SuperTuxKart holds its 120 fps cap at 2880x1800. This lives in `spike/gpu/` and is not yet part of the `tug` command; see [Linux on the Mac's GPU](#linux-on-the-macs-gpu).

## How it runs

```text
   docker run / docker compose up / docker buildx / tug clock
                         |
                         v
   .-------------------------------------------.
   | ~/.tug/docker.sock, held by launchd       |      after 60 s with no client:
   '---------------------+---------------------'      the VM shuts down, tugd exits,
                         | first connection           the Mac gets its memory back
                         v                                       ^
   .-------------------------------------------.                 |
   | tugd   Swift and libkrun on Apple's       | ----------------'
   |        Hypervisor.framework               |
   '---------------------+---------------------'
                         | vsock / virtio-fs / Mac file events as inotify
                         v
   .-------------------------------------------.
   | Linux 6.18 with Tug's patches             |
   | boots in 0.33 s, stock dockerd, buildkit  |
   |                                           |
   |   .-----.   .-----.   .-----.   .-----.   |
   |   | web |   | db  |   | api |   | x86 |   |
   |   '-----'   '-----'   '-----'   '-----'   |
   '-------------------------------------------'
```

Nothing of Tug runs while you aren't using Docker. The next command boots the VM again and gets its answer in about a second.

## Clocks

Every container follows the Mac's clock, also after the Mac sleeps or its clock is set. Any container, or a whole compose project, can be moved to another time while it runs, so you can test the end of a trial or a cron at midnight without touching the Mac:

```text
  the Mac            12 Dec 09:00   ---------------------->   move it back a week: nothing breaks
  web                12 Dec 09:00   ---------------------->   follows the Mac
  billing            11 Jan 09:00   ======================>   tug clock billing +30d
  checkout, cart     12 Dec 07:00   ======================>   tug clock --project shop -2h
  legacy             01 Jan 09:00   ======================>   label tug.clock=2026-01-01T09:00:00
```

## Linux apps as Mac windows

```text
  .--------------------------------------------------------------------------.
  | GIMP  File  Edit  Select  View  Image  Layers                      9:41  |
  |                                                                          |
  |  .------------------------------.     .--------------------------.       |
  |  | o o o    GIMP                |     | o o o    xterm           |       |
  |  |------------------------------|     |--------------------------|       |
  |  |                              |     | dev@dev:~$ gimp &        |       |
  |  |      a Linux app, drawn      |     | dev@dev:~$ _             |       |
  |  |      in its own Mac window   |     |                          |       |
  |  |                              |     '--------------------------'       |
  |  '------------------------------'                                        |
  |                                                                          |
  |         .--------------------------------------------------.             |
  |         |  Finder  Safari   Ghostty   [ GIMP ]   [ xterm ] |             |
  |         '--------------------------------------------------'             |
  '--------------------------------------------------------------------------'
```

```text
   app in a machine or container            the VM                       the Mac
  .------------------------------.     .----------------------.     .--------------------.
  | GIMP, Firefox, gedit, xterm  | --> | Wayland compositor,  | --> | one host process   |
  | Wayland or X11               |     | Xwayland for X11     |     | per app: NSWindow, |
  '------------------------------'     | frames LZ4 packed    |     | Dock icon, sound,  |
                                       '----------------------'     | clipboard, drops   |
                                                                    '--------------------'
```

A small moving square costs the Mac 10 % of a core at 120 frames a second. A full window of changing pixels holds 120 fps when it compresses and 54 when it is noise (`bench/linux-gui-spikes.md`). X11 programs draw at 1x and the Mac scales them up; GNOME apps that draw their own header bar get a borderless Mac window with the Mac's shadow, and dialogs open as windows of their own.

```
tug machine create <name> [--image ubuntu:24.04] [--arch arm64|amd64] [--clock <time>]
tug machine list | info | start | stop | delete <name>
tug machine shell <name> [-- <command>...]
tug app run [--machine <name> | --container <name> | --image <image>] [--clock <time>] -- <command>...
tug app list | windows | stop <session>
```

A container shows its windows on the Mac with the label `tug.gui=true` (`docker run --label tug.gui=true ...`). An app can run on a moved clock like any container: `tug app run --image <image> --clock -30d -- <command>`. `tug clock --machine <name>` moves a machine's clock. Measurements and known limits for machines are in `bench/machines.md`, and for app windows in `research/linux-gui-bugs.md`.

## Numbers

Tug against OrbStack 2.2.5 on an M4 Pro, Tug at 4 CPUs, OrbStack at 12. Medians; every row, the raw output and the rows where Tug is behind are in `bench/final-benchmarks.md`.

| | Tug | OrbStack |
|---|---|---|
| `docker run --rm alpine true` | **0.117 s** | 0.242 s |
| Mac memory, idle for 60 s | **0 MB**, the VM is off | 1243 MB |
| Mac memory, VM up with no containers | **460 MB** | 1243 MB |
| Mac memory, seven-service stack 25 min after load | **1.71 GB** | 2.38 GB |
| VM process CPU with that stack idle | **7.4 %** of a core | 9.5 % |
| Postgres, `pgbench` on a volume | **18,794 tps** | 5,463 tps |
| fio 4k random writes | **237k IOPS** | 90k IOPS |
| container to container | **137 Gbit/s** | 109 Gbit/s |
| a Mac file edit reaching `fs.watch` in a container | **15 ms** median | |

Where Tug is behind: published ports carry about 30 % less from the Mac (32 against 46 Gbit/s on one stream), large sequential reads are slower, and a cold start costs a second that a running OrbStack doesn't pay.

## Install

Tug needs an Apple silicon Mac with macOS 26 or later. To build it you need Xcode's command line tools, a Rust toolchain (`brew install rustup && rustup default stable`, then put `$(brew --prefix rustup)/bin` on your `PATH`), git, and a Docker engine for the guest build (OrbStack or Tug itself).

```
guest/build.sh      # guest kernel, FEX, root disk and guest programs, built in containers
./build.sh          # libkrun, tug and tugd in build/tug
build/tug/bin/tug install
```

`guest/build.sh` runs six steps, which can also run on their own: `guest/kernel/build.sh`, `guest/agent/build.sh`, `guest/fex/build.sh`, `guest/compositor/build.sh`, `guest/mesa/build.sh` and `guest/rootfs/build.sh`. The last one packs what the others built, so run it after any of them. `BUILD_CONTEXT` picks the Docker engine they build in, `orbstack` by default; it must be running, and `guest/build.sh` stops at once when it is not. `./build.sh` needs the guest's kernel and root disk, so on a new Mac run `guest/build.sh` first. To build two checkouts side by side, give each its own `BUILD_NAME` (the build containers' name, and FEX's build folder) and `KERNEL_TREE` (the kernel source folder in the `tugbuild-cache` volume).

`./build.sh` first runs `vendor/libkrun/build.sh`. It clones libkrun at the commit pinned in that script into `build/libkrun`, applies `vendor/libkrun/patches/*.patch` in order, and builds it with cargo. The library goes to `build/tug/lib`, next to `tugd`. Each patch starts with what it changes, why, and what it gained. The guest kernel's patches are in `guest/kernel/patches`.

`tug install` adds a launchd agent that owns `~/.tug/docker.sock` and starts `tugd` on the first connection, and a docker context called `tug`. It does not change your current docker context. Use Tug with `docker --context tug`, `DOCKER_CONTEXT=tug`, or `docker context use tug`.

Tools that do not read docker contexts, such as Testcontainers, find Tug through `DOCKER_HOST=unix://$HOME/.tug/docker.sock`; Testcontainers also reads `docker.host=unix:///Users/<you>/.tug/docker.sock` from `~/.testcontainers.properties`. Tug does not create `/var/run/docker.sock`, which needs root, so `docker buildx ls` lists the `default` context with an error; the `tug` builder is the one in use.

To update a copy installed from `~/tug` after a build: `tug stop`, stop `tugd`, `ditto build/tug ~/tug`, then `tug install` again. The Tug app with the VM screen and app launchers is built apart, with `app/run.sh build`; its lists stay empty until a machine or VM exists.

`tug uninstall` removes the agent and the context. It keeps `~/.tug`, which holds your images, containers and volumes on `data.img`.

## Commands

```
tug start             boot the VM now
tug stop              stop the containers and the VM
tug status [--json]   VM state, memory and CPU on the Mac, running containers and their clocks
tug doctor [--json]   check the Mac, the install and the engine; starts the VM to ping Docker
tug clock <container> <time|reset>
tug clock --project <compose project> <time|reset>
```

Exit codes: 0 done, 1 failed (one line on stderr), 2 wrong usage, 3 Tug not installed or not running. `tug status --json` never starts the VM and prints `{"version":1,"vm":"stopped"}` when it is stopped. `AGENTS.md` has the JSON shapes and what scripts can rely on.

Bind mounts work for folders under `/Users`, the only folder the VM shares. Creating a container that binds an existing path in a place only a Mac has (`/tmp`, `/private`, `/var/folders`, `/Volumes`, `/Applications`, `/Library`, `/System`, `/cores`, `/opt/homebrew`, `/usr/local`) fails with an error naming the path. Any other path outside `/Users`, such as `/`, `/etc/ssl/certs` or `/var/run/docker.sock`, is the VM's own, as with any Linux engine.

## Settings

`~/.tug/config.json`, every key optional:

```
{ "idleStopSeconds": 60, "cpus": 4, "memoryMiB": 8192, "diskFlush": "fsync", "subnet": "192.168.205.0", "portsOnAllAddresses": false, "x86": "fex" }
```

`idleStopSeconds` is how long the VM waits with no running container and no connected Docker client before it stops. A container that Docker restarted by its restart policy counts as running once it has stayed up 10 s, so one that crashes in a loop does not keep the VM up. A container you stopped stays stopped when the VM boots again, also one with `restart: always`, until you start it; one that was running when the VM went down (`tug stop`, a Mac restart, a crash) starts again as its restart policy says. `diskFlush` decides what a program's fsync in a container does to the disk image file on the Mac before the call returns:

| Value | On the Mac | Survives |
|---|---|---|
| `none` | nothing | a crash of the VM. A crash or power loss of the Mac can lose recent writes |
| `fsync` (default) | `fsync` | a crash of the VM or of macOS. After a power loss the drive may have written its cache out of order, so the last commits can be lost or a database left needing repair |
| `barrier` | `fcntl(F_BARRIERFSYNC)` | as `fsync`, and after a power loss the drive has kept the order of writes: the last commits can be lost, but what is on disk is consistent |
| `full` | `fcntl(F_FULLFSYNC)` | everything a program fsynced, also after a power loss. Each flush waits for the drive to empty its cache |

What each costs is in `bench/fix-batch-c.md`. An fsync on a bind mounted file is always an `fsync` of that file on the Mac before the call returns.

`portsOnAllAddresses` opens published ports that name no address on every address of the Mac, as stock Docker does, instead of on localhost only.

`x86` is the translator x86 programs run under, `fex` or `qemu`; see x86 images.

`subnet` is the /24 the VM network uses on the Mac. Without it Tug takes the first of 192.168.205.0, 192.168.215.0 and 192.168.225.0 that no interface on the Mac uses, such as your LAN or another VM tool. If none is free, Docker commands fail with a message that names what uses each one.

## Memory

`memoryMiB` is the most the VM may take, not what it holds. `tugd`'s memory on the Mac follows what the containers use and falls again after work:

- Memory a container frees goes back to the Mac in blocks of 128 KiB, within seconds for most of it. macOS gets the pages at once, they are not held until it runs short.
- Once a minute the VM gives back file cache that nothing has used lately, and after a minute with little activity on the disk and on bind mounts all file cache that no process maps. While bind mounts are busy, such as a tar or an npm run repeated within a minute, their cache stays. The Mac caches the disk image and bind mounted files itself, so the next read is served from there.
- When free memory has scattered into pieces smaller than a block, the VM moves used memory together so the pieces can go back.

`tug status` shows the memory `tugd` holds on the Mac, the same number as Activity Monitor's Memory column, and each guest page is in it once. It is the containers' memory, the guest's file cache still in use, about 190 MB the Linux kernel sets aside at boot for an 8 GiB VM, and 45 MB for `tugd` itself.

## Container clocks

Every container runs on its own clock, which follows the Mac's until you move it:

```
tug clock my-container -30d
tug clock --project my-compose-project +60d
tug clock --project my-compose-project reset
```

The value is an offset from the Mac's clock (`-30d`, `+2h`, `+90m`, `+45s`) or a moment the container's clock moves to, in UTC (`2026-01-01T09:00:00`) or with a zone (`2026-01-01T09:00:00+05:30`). `--project` moves every running container of a compose project by the same amount at once, so they agree to the second. `reset` puts each container back on its `tug.clock` label, or on the Mac's clock if it has none.

A container can also start on a moved clock, with the label `tug.clock` and the same values:

```
docker run --label tug.clock=-30d alpine date
```

In compose, put the label on each service:

```
services:
  api:
    labels: { tug.clock: "-30d" }
```

`tug.clock=none` keeps a container on the VM's own clock, for the rare program that must share it; its clock cannot be moved. A container that shares another container's processes (`--pid=container:<name>`, compose `pid: service:<name>`) shares that container's clock. Only the wall clock moves: `CLOCK_MONOTONIC`, `CLOCK_BOOTTIME` and uptime stay as they are.

Every container follows the Mac's clock by default, also after the Mac sleeps or its clock is set.

## File watching

A change made on the Mac to a folder that a running container bind mounts reaches the container as a normal Linux file event, so `inotifywait`, `fs.watch`, chokidar, nodemon, `tsc --watch` and Vite react to it without polling. It arrives 15 to 40 ms after the change.

- Tug watches only the folders that running containers bind mount, and stops watching when they stop. With no bind mount nothing is watched.
- A change made inside the VM is not sent back to it as an event a second time, and nothing on the Mac is touched: Tug reads file names and attributes, never contents, modes or times.
- Events: a new file gives `IN_CREATE`, `IN_MODIFY` and `IN_CLOSE_WRITE`; an edit gives `IN_MODIFY` and `IN_CLOSE_WRITE`; a mode or time change gives `IN_ATTRIB`; a delete gives `IN_DELETE` and `IN_DELETE_SELF`; a rename gives `IN_MOVED_FROM` and `IN_MOVED_TO` with a shared cookie. Linux gives one `IN_MODIFY` per write; Tug gives one per change it sees on the Mac, and never `IN_OPEN`, `IN_ACCESS` or `IN_CLOSE_NOWRITE`, because the Mac does not report reads.
- A rename to or from a folder no container mounts shows as a delete or a create.
- macOS merges changes to one file within about 30 ms, so a file written twice in quick succession gives one event.
- When macOS drops events in a storm of changes, such as a large `git checkout`, Tug offers every path in the watched folder to the guest, up to 20,000 at a time. Watchers then get an event for every file in it, changed or not.

## File owners in bind mounts

In a container, the Mac user's files in a bind mount belong to whoever looks at them: a process running as uid 1000 sees them as owned by uid 1000, and root sees root. Any container user can read and write what the Mac user can, so images that run as a user of their own (Kafka, Elasticsearch, Cassandra, MinIO, RabbitMQ, ScyllaDB) work on a normal Mac folder, and `git` finds no dubious ownership.

- Files and folders a container creates belong to the Mac user on the Mac, with the mode the container gave them (644 and 755 with the usual umask). Tug writes no extended attribute for them.
- `chmod` changes the mode on the Mac, so the executable bit and set-group-ID folders keep working. `chown` succeeds and changes nothing, since the owner is always whoever looks.
- Files that an earlier Tug gave an owner of their own (the extended attribute `user.containers.override_stat`) keep that owner and mode.
- A file the Mac user cannot write, such as one owned by another Mac user, stays read only in the container.

## x86 images

`--platform linux/amd64` images run under FEX, which translates x86-64 code to arm64. Long running work takes 1.5 to 2 times as long as on arm64; QEMU took 3.6 to 17 times as long. Work made of many short processes, such as a Go build, pays FEX's translation again in each process and took 8 times as long (QEMU 15).

Rosetta is Apple's, and Apple lets it run only under its own Virtualization framework, which checks that before it starts. Tug runs on Hypervisor.framework through libkrun, so it does not use Rosetta.

FEX is built from source by `guest/fex/build.sh` with the patches in `guest/fex/patches`. Four of them fix FEX itself, so that runtimes which compile and patch their own code and steer their threads with signals (Java, .NET, Go) run correctly; `bench/x86-jit.md` has the causes and `bench/scripts/tug/x86/regress.sh` the tests. If FEX cannot run on the Mac, the VM uses QEMU instead when it boots. `tug status` shows which one is the default, and names any running container that uses the other.

A container can choose its translator with a label, and `"x86": "qemu"` in `~/.tug/config.json` changes the default for all containers:

```
docker run --platform linux/amd64 --label tug.x86=qemu eclipse-temurin:21-jre java -version
```

In compose, put `labels: { tug.x86: qemu }` on the service. Every program in the container, its children and `docker exec` sessions use the same translator. 32-bit x86 programs always run under FEX. Containers that Docker-in-Docker starts inside a container use FEX.

## Ports

Inside the VM a published port behaves as with stock Docker: it listens on every address, so other containers reach it at the bridge gateway (172.17.0.1) and Testcontainers running in a container can connect back. On the Mac, `-p 8080:80` opens only on localhost (127.0.0.1 and ::1), so a database is not open to your network by default, while `-p 0.0.0.0:8080:80` or `-p [::]:8080:80` opens on every address as asked. Set `"portsOnAllAddresses": true` in `~/.tug/config.json` to get Docker's stock behaviour for ports that name no address; TCP and UDP follow the same rules.

If the port is taken on the Mac, `docker run` fails with Docker's own "port is already allocated" message. `docker port` shows the address in the VM, so it says 0.0.0.0 for a port that is on localhost on the Mac. A random port with an explicit address (`-p 0.0.0.0::80`) opens on localhost only.

`host.docker.internal` and `gateway.docker.internal` resolve in every container to the Mac's end of the VM network. A server on the Mac that listens on every address (0.0.0.0) answers there; one that listens only on 127.0.0.1 does not.

With `--network=host` a container shares the VM's network, so its ports are on the VM's address (`192.168.205.2` by default), not on the Mac's localhost.

## Desktop VMs

A desktop VM is a whole Linux system with its own kernel, installed from the distribution's ISO and shown in a Mac window. It runs on Apple's Virtualization framework in its own `Tug VM` process, apart from the Docker VM, so tugd does not need to run for it.

```
tug vm create ubuntu --iso ~/Downloads/ubuntu-26.04.1-desktop-arm64.iso
tug vm open ubuntu
```

`create` takes `--cpus` (4), `--memory` (4G) and `--disk` (64G). The disk is sparse and takes space on the Mac only as the guest writes to it. `--iso` also takes a URL, downloaded into the VM's folder, and `--sha256` checks the image. The installer is attached until the disk has a partition table, so after the install the VM boots from its disk alone.

```
tug vm list [--json]
tug vm info <name> [--json]
tug vm open <name>             start or resume, and show the window
tug vm start <name> --headless
tug vm suspend <name>
tug vm stop <name> [--force]   shut the guest down, or cut it off with --force
tug vm set <name> [--cpus N] [--memory 8G] [--display sharp|smooth]
tug vm delete <name>
```

`set` changes a VM that is not running. New CPUs or memory on a suspended VM discard its saved state, so `set` asks for `--discard-state` first.

Closing the window suspends the VM to disk: its memory is written to `state.vzsave`, the process ends, and the VM holds no memory or CPU until it is opened again. Quitting `Tug VM` or logging out of the Mac does the same. `stop` discards a saved state, so the next open boots fresh. If the `Tug VM` process is killed, the next open boots fresh and says that the VM was not shut down. A saved state opens only while the Mac is unlocked: an open that cannot restore it keeps the state, does not boot, and says so; open it again once unlocked, or `tug vm stop --force <name>` to discard it.

The guest's resolution follows the window. **View > Sharp**, on by default, draws one guest pixel per screen pixel; turn it off for the point resolution scaled up by the window, which takes about half the CPU. If the guest's text is tiny in Sharp mode, set its display scale to 200% (GNOME: Settings > Displays). **View > Capture System Keys** sends Cmd+Tab and the like to the guest. Copy and paste work both ways through the guest's `spice-vdagent`, which Ubuntu's desktop ships. Each VM lives in `~/.tug/vms/<name>/`: `config.json`, `disk.img`, `efi-vars`, `machine-id`, `state.vzsave` while suspended, and `control.sock` while running.

Guest graphics in a desktop VM are drawn by the CPU (Apple's framework gives Linux guests no GPU; the GPU path below uses libkrun instead), which is fine for editors, terminals, a browser and 1080p video: a window drag holds 55 fps and 1080p30 video plays at full rate, at one to two cores of the Mac (`bench/linux-gui-spikes.md`). GNOME's overview switches without its animation. The Mac's home folder is shared with the tag `mac` and Rosetta with the tag `rosetta`. The VM has its own address on the framework's NAT network, not on the containers' network.

### Guest tools

`tug-guest` is a small service for the guest (arm64 Linux with systemd, tried on Ubuntu 26.04 and Fedora 44). Each time the VM starts or resumes it sets the guest's clock to the Mac's and starts the clipboard agent of the logged-in user again, both of which a resume otherwise leaves behind. It also mounts the Mac's home folder at the same path as on the Mac (`/Users/<you>`), names the Mac `host.docker.internal` in `/etc/hosts`, and registers Rosetta, so x86-64 Linux programs run. Install it once, in a terminal in the guest:

```
sudo mount --mkdir -t virtiofs mac /mnt/mac
sudo /mnt/mac/.tug/guest-tools/install.sh
```

`Tug VM` puts the install folder in `~/.tug/guest-tools` each time it starts a VM, so running the install script again updates the tools (mount first if the guest has restarted). `tug vm info <name>` shows `Guest tools connected, version 1` once they talk to the Mac. Without them the VM works as before, and the home folder mounts by hand with the first command.

`host.docker.internal` reaches Mac servers that listen on every address, not ones on 127.0.0.1 only. Files the guest writes in the Mac's folders belong to you on the Mac. macOS asks once whether `Tug VM` may open Desktop, Documents and Downloads; `Tug VM` asks when its window first shows, so answer then. While a question is unanswered, the guest's first look into that folder makes every access to the share wait until someone answers, also while the Mac is locked; the clock, clipboard and the rest of the guest tools keep working.

## Linux on the Mac's GPU

This is a spike: it works end to end on an M4 Pro with macOS 27, but it runs from scripts in `spike/gpu/` and its own window app, not from `tug`. The full log, with every failure and number, is `research/linux-gpu-spike.md`; the plan is `research/linux-gpu.md`.

The guest runs on libkrun with a virtio-gpu device. Its Mesa Venus driver sends Vulkan calls to virglrenderer on the Mac, which runs them on KosmicKrisp, Mesa's Vulkan driver for Metal. OpenGL in the guest is Zink on top of that Vulkan.

```text
   SuperTuxKart     GNOME Shell     Firefox WebRender     GTK 4 apps
        |                |                  |                  |
        '----------------+--------+---------+------------------'
                                  |
                       OpenGL 3.3 / ES 3.1, Zink                          Linux guest
                                  |
                       Vulkan 1.4, Mesa Venus
                                  |
   - - - - - - - - - - - - - virtio-gpu - - - - - - - - - - - - - - - - - - - - - - -
                                  |
                       virglrenderer, steamac's fork                      the Mac
                                  |
                       KosmicKrisp, Vulkan on Metal, 16 patches
                                  |
                       Metal  -->  the M4 Pro's GPU
```

The pieces and their patches:

| Part | What Tug adds |
|---|---|
| KosmicKrisp (Mesa) | Transform feedback and geometry shader patches ported from steamac (`spike/gpu/kosmickrisp-patches/`), which lift Zink from OpenGL 2.1 to 3.3 core and ES 3.1; the patched tree is branch `tug-gpu` of [kratos-respawned/mesa](https://github.com/kratos-respawned/mesa/tree/tug-gpu) |
| virglrenderer | steamac's fork, built by `build-virglrenderer-fork.sh`; the patched tree is branch `tug-gpu` of [kratos-respawned/virglrenderer](https://github.com/kratos-respawned/virglrenderer/tree/tug-gpu) |
| libkrun | Tug's 25 patches plus steamac's GPU, sound and input set (`steamac-patches.txt`); the patched tree is branch `tug-gpu` of [kratos-respawned/libkrun](https://github.com/kratos-respawned/libkrun/tree/tug-gpu) |
| Guest kernel | `guest/kernel/build.sh gpu`, with the virtio-gpu blob alignment fixes |
| Window | `spike/gpu/window/`: the guest's scanout in a Mac window at the display's refresh, with keyboard, pointer, sound and a vmnet network |

What runs on it:

| Test | Result |
|---|---|
| vkmark in a container on Tug's own VM | Every scene, `Virtio-GPU Venus (Apple M4 Pro)`, Vulkan 1.4 |
| SuperTuxKart 1.5 under gamescope, Vulkan | 119 fps average at 1440x900, 1920x1200 and 2880x1800 (its 120 cap), 1 % lows 61 to 68; llvmpipe managed 18 frames a second in the window |
| Fedora 44 Workstation, its own disk image booted through EFI | GNOME Shell on Zink, overview at 103 fps and a window drag at about 90 to 100 fps at 2880x1800 |
| glmark2 at 2880x1800 | 1773 on Zink over Venus against 39 on llvmpipe, 45x |
| GTK 4 apps | GL renderer on an ES 3.1 context |
| Firefox 161 | Hardware WebRender, WebGL 1 and 2 on the GPU |

To run it, build the host stack once (`build-kosmickrisp.sh`, `build-virglrenderer-fork.sh`, `build-libkrun.sh`), then `spike/gpu/run-window.sh game` for SuperTuxKart or `spike/gpu/run-window.sh desktop` for a Fedora Workstation disk image placed at `$SPIKE/fedora-desktop/disk.raw` (`SPIKE` is the folder that holds the host builds). Closing the window stops the VM.

Still short: OpenGL 4.x (Metal has no RGB32 texel buffers or pipeline statistics counters), GTK's Vulkan renderer without forcing (KosmicKrisp offers only linear DRM modifiers), and hardware video decoding in Firefox. The window app holds about 1.5 GB at the game's menu and 2.1 GB mid-race with a 2 GiB guest. Windows games are not a goal here; they belong to a separate project.

## Known limits

- Bind mounts cache what the Mac's files look like for a short time: names for 0.5 s and sizes, times and modes for 0.1 s. A file the Mac creates, changes, renames or deletes shows in a container within that time; `bench/scripts/tug/fresh.sh` checks it.
- An x86 JVM under FEX uses about 1 GiB more memory than the same JVM on arm64, and under steady load the amount still rises slowly. Give such a container a memory limit of 2 GiB or more, use the arm64 image, or run it under QEMU with the label `tug.x86=qemu`, where memory stays flat and compiled Java code runs about 3 times slower than under FEX.
- .NET x86 images under QEMU need `DOTNET_EnableWriteXorExecute=0`: QEMU does not see code that .NET writes through a second mapping. Under FEX they need nothing.
- A shifted clock does not change file times, process start times or kernel log times, and services outside the VM see the real time, so certificates can look expired or not yet valid.
- `docker restart` puts a container back on its label clock, or on the Mac's clock if it has none.
- `docker network create --ipv6` works and containers on such a network reach each other over IPv6, but nothing reaches the internet over IPv6: the VM's network on the Mac carries IPv4 out only.
- Published ports on a specific address other than 127.0.0.1, ::1, 0.0.0.0 or :: do not work.
- Ports are reached through the VM's internal channel, not its network address, because macOS local network privacy keeps a launchd agent off the VM subnet. A connection that has moved 1 MiB moves on to a TCP connection the VM opens to tugd; one stream carried 21 to 36 Gbit/s between the Mac and a container, against 43 for OrbStack (`bench/perf-bind-net.md`).
- Moving a clock forward expires Redis keys with a TTL and lets Kafka delete time-retained data at once, as if that time had passed. After `tug clock reset` from a forward move, Postgres takes no timed checkpoints until real time reaches the moved time. Pause producers around a jump.
- A SQLite database in WAL mode must not be open from a Mac program and a container at the same time: they do not share its memory map, and the file gets corrupted. Containers sharing one database among themselves are fine.
- A bind mount has the Mac's case-insensitive file names, and MySQL does not notice: `Foo` and `foo` are the same table file. Set `lower_case_table_names=2` or keep MySQL's data in a volume.
- `host.docker.internal` reaches Mac servers that listen on every address (0.0.0.0), not ones that listen only on 127.0.0.1.
- With `--network=host` a container's ports are on the VM's address, not on the Mac's localhost.
- The default seccomp profile blocks `io_uring`, as in stock Docker; MariaDB and ScyllaDB fall back to Linux AIO. `--security-opt seccomp=unconfined` allows it.
- Killing `tugd` stops the VM at once, as a power cut would. Data a container had not flushed is lost; the next Docker command starts the VM again.
- Only one `tugd` runs at a time. While the launchd agent is installed, run Tug through `tug start` and `docker`, not by starting `tugd` yourself.

## License

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, change and share for any noncommercial purpose. Third-party code keeps its own license, listed in [NOTICE](NOTICE): the compositor (Apache-2.0, from wprs), kernel patches (GPL-2.0), and patches to libkrun, virglrenderer, Mesa and FEX (each under its project's license).
