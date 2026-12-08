# Tug: research and plan

Tug runs Docker containers on macOS with as little overhead as the platform allows. It has no license check and makes no network calls of its own, and it can give any container its own clock.

Written 2026-12-04 on an M4 Pro, 24 GB, macOS 27.0.1. Items marked "unverified" come from reading, not from a run. Prove them in the spike that names them before building on them.

## What the user wants

1. Full Docker compatibility. The `docker` CLI, compose and buildx work unchanged.
2. Near zero overhead in memory, idle CPU, disk and start time.
3. Changing the Mac's clock never breaks Tug. Containers follow the Mac's clock by default.
4. A container, or a group of containers, can run on a different clock.

## Baseline seen on this machine

Phase 0 is done. Full numbers and rerunnable scripts are in `bench/baseline.md` and `bench/scripts/`. OrbStack 2.2.5 with the user's 10 containers running:

| Measure | OrbStack | What it means for Tug |
|---|---|---|
| Helper memory | 2.9 GB, of which containers use 1.6 GiB | About 1.36 GiB is VM overhead (0.49 GiB page cache, 0.45 GiB slab). This is the main target. |
| Memory after load | Peaked at 8.6 GB, back to 2.9 GB in minutes | OrbStack does return memory. Tug must match this, so the balloon spike moves up to phase 1. |
| Idle CPU | 8.3% of a core, about 4.5% of it the VM itself, 19 wakeups/s | Target under 1% for the VM. |
| Container start | 257 ms | Match. |
| `npm ci`, 44k files | bind mount 6.89 s, volume 5.20 s, native 4.62 s | Bind mounts are only 1.3 times a volume. Plain virtiofs must get near this or Tug loses. |
| Metadata reads | `find` 0.28 s on bind mount, 0.032 s on volume | About 10 times slower. Room to win. |
| Postgres | 5388 TPS | Match. |
| Mac to container network | 26 Gbit/s, 0.28 ms per HTTP request | The localhost proxy must not be far below this. |
| Disk image | Grew 5.0 to 7.4 GB, did not shrink after deleting 2.5 GB | Room to win with discard and trim. |
| App and GUI | 702 MB on disk, 86 MB GUI process | Tug has no GUI process. |

Measure Tug's memory with `vmmap --summary` or `top -stats mem`. The `footprint` tool does not count guest RAM, and RSS under-reports (1.5 GB against the real 2.9 GB).

## Phase 1 result: the VM runs on libkrun, not Virtualization.framework

Full numbers are in `bench/phase1.md`. Both back ends boot our 6.18.66 kernel with stock Docker 29.10.1, at 4 CPUs and 8 GiB.

| Test | OrbStack | Virtualization.framework | libkrun |
|---|---|---|---|
| Cold boot to `docker version` | not measured | 0.79 s | 0.33 s |
| Idle, no containers | n/a | 543 MB, 0.41% CPU | 685 MB, 0.46% CPU |
| Memory after a 4 GiB load | 8.6 GB back to 2.9 GB in minutes | stays at 4.6 GB | 5.5 GB back to 0.8 GB in 17 s, by itself |
| `npm ci` on bind mount | 6.89 s | 15.45 s | 14.37 s |
| `alpine true` start | 257 ms | 302 ms | 306 ms |
| Disk space after delete and trim | never shrank | returns | returns |

Decision: libkrun (`Sources/tugkrun`). The framework's balloon did not return memory in 5 of 6 tries and has no free page reporting. Sections below that name Virtualization.framework are superseded by this.

Open risks on libkrun, checked in phase 2: network runs through gvproxy in userspace and its speed is unmeasured, Rosetta has no supported path, and bind mounts are 2.1 times slower than OrbStack. pgbench numbers from phase 1 are not comparable because disk flushing was relaxed.

## Phase 2 result: the clock works, network moves to vmnet

Full numbers are in `bench/phase2.md`.

- **Clock.** The kernel patch (`guest/kernel/patches/timens-realtime.patch`, 11 files, 109 lines added) and `tug-runc` pass every test: musl, glibc, static Go, Node, Python, Java, Postgres, timers, `docker exec`, changing a running container, and a compose project on one clock. An unshifted container is not slower (12.3 ns per `clock_gettime` against 13.1 unpatched). Offsets are whole seconds. `clock_settime` inside a shifted container fails with EPERM.
- **Clock limits.** File timestamps and process start times stay on VM time. Only labelled containers can be changed while running (`tug.clock=+0s` means VM time, changeable later). `docker restart` resets to the label.
- **Network.** vmnet through the signed helper `tugvmnet` gives 13.7 Gbit/s Mac to container, against 1.75 on gvproxy and 26.2 on OrbStack. No root needed. `tugforward` puts ports on localhost at the same speed. Open bug: `ab -c 16` without keep-alive gets connection resets after about 4355 new connections on vmnet.
- **Bind mounts.** No setting helps (`npm ci` 13.62 s against OrbStack's 6.89 s). Each open and close is a round trip to the Mac on one queue, and libkrun exposes no cache settings. Fixing it means building libkrun from source with changes. This is now phase 4.
- **x86 images.** libkrun has no Rosetta. QEMU through binfmt_misc works and is 4 to 10 times slower than arm64. Of the user's images only `redis-commander` is amd64, so this is acceptable for now.
- **Bug to fix in phase 3.** `docker run -i` and `docker exec -i` with piped stdin never finish, because the socket relay does not pass end of input to the guest.

## Phase 3 result: daemon and CLI work

Full numbers are in `bench/phase3.md`. `tugd`, the `tug` CLI and the Go guest agent replace the spike scripts. Passing: cold `docker ps` in 0.47 s, `tug stop` in 22 ms, idle stop to zero processes, piped stdin, automatic localhost ports, the compose copy of the user's stack, volumes across restarts, project clock, simulated clock follow, recovery after `kill -9`. With that stack idle Tug used 2.6 to 2.7 GB and 5.2 to 7.2% CPU (6 containers, 4 CPUs) against OrbStack's 2.9 GB and 8.3% (10 containers, 12 CPUs), so this is not yet a like for like win.

Settled at the end of phase 3 (see "Completion" in `bench/phase3.md`):
1. **vmnet subnet leak fixed.** The network now starts through `vmnet_start_interface` with an explicit address range (192.168.205.0/24, then .215 and .225 if a Mac interface already uses one; `subnet` in config.json overrides). macOS frees that interface within 1 s of the process ending, also after `kill -9`, and it never takes a subnet from the shared pool. 30 start/stop cycles, 30 idle stops and 10 kills left no interface behind. Only one tugd can run, and when the VM cannot start every Docker command gets the reason as a Docker error while launchd starts tugd once per command, not in a loop. The pool on this Mac is still used up from earlier builds; Tug no longer needs it.
2. **Container start fixed.** Cause: launchd runs an agent without a `ProcessType` with macOS timer coalescing, so a 1 ms sleep in the guest took 5 ms, and veth deletion waits on jiffy based RCU and refcount sleeps that a HZ=100 kernel makes 10 ms long. `ProcessType` is now `Interactive` and the kernel runs at HZ=1000: `docker run --rm alpine true` takes 93 ms back to back (was 765 ms in the same session).
3. Fresh install, idle and memory return rerun on the final build; clock follow on wake and on a real clock change is still untested.

Also learned: libkrun keeps closed vsock descriptors for 5 s, listens with a backlog of 5, and spins a core for 5 s when the guest closes a connection first. `tugd` works around all three. Default disk flush is a normal `fsync` on the image (not `F_FULLFSYNC`), 16k pgbench TPS against 27k with flushing off. Mac to container throughput goes through the guest agent over vsock, since macOS local network privacy blocks a launchd agent from the vmnet subnet (confirmed again at the end of phase 3, also with an embedded Info.plist).

## Phase 3 completion (2026-12-05)

Full numbers are in the "Completion" section of `bench/phase3.md`.

- **Network leak fixed.** `tugd` now uses `vmnet_start_interface` with an explicit address range, which takes nothing from the shared pool, and macOS removes the interface within 1 s when the process dies. 30 start and stop cycles, 30 idle stops and 10 hard kills all passed with no interfaces left. It tries 192.168.205.0/24, then .215, then .225, skips ranges already on a Mac interface, and `subnet` in `~/.tug/config.json` overrides.
- **Container start is 101 ms** (OrbStack 257 ms). The regression was macOS timer coalescing on a launchd agent with no `ProcessType`, stretching 10 ms kernel ticks. Fixed with `ProcessType: Interactive` and `CONFIG_HZ_1000`.
- **Idle with no containers:** 579 to 592 MB, 0.5 to 0.6% CPU. Memory return: 5.6 GB back to 730 MB in 16 s.
- **With the six service stack idle:** at 4 CPUs / 8 GiB Tug is level with OrbStack on CPU and 0.1 to 0.2 GB lower on memory. At 12 CPUs / 12 GiB Tug is behind: 3.0 GB against 2.8 GB and 1 to 1.5 points more CPU. VM overhead is about 2.1 GB against 1.2 GB, mostly freed guest memory not handed back.
- **Ports stay on vsock** (6.8 Gbit/s). A launchd agent cannot get local network access to the VM address. A signed app bundle might, which is GUI-time work.

Open:
1. **The VM lost internet access twice** while the Mac was online (gateway and DNS reachable, nothing beyond). Cause not found. It may be tied to this Mac's used-up vmnet pool, which only a reboot clears. Recheck after a reboot.
2. Memory overhead at 12 CPUs.
3. Create plus start doubles when runs are 0.5 s apart, so the guest is slow to wake from idle.
4. Clock follow on wake and on a real clock change is untested.

## Phase 4 result: bind mounts (2026-12-05)

Full numbers are in `bench/phase4.md`. libkrun is now built from source with 10 patches in `vendor/libkrun/patches/`, plus 3 new guest kernel patches.

| 44k files, seconds | `npm ci` | `find` | `tar` read |
|---|---|---|---|
| Native Mac | 4.30 | 0.28 | |
| OrbStack today | 6.15 | 0.268 | 1.40 |
| Tug before | 13.44 | 1.48 | 8.65 |
| Tug after | 7.53 | 0.210 | 1.89 |

- Tug wins `find`, is 22% behind on `npm ci` and 0.5 s behind on `tar`. A request round trip went from 32.7 to 2.5 microseconds. What is left in `npm ci` is APFS file creation on the Mac (89.5 microseconds per file). How OrbStack does that 1.4 s faster is unknown.
- `bench/scripts/tug/fresh.sh` passes 64 of 64: Mac changes are seen in the container within 0.54 s, git status is right, locks, links, modes and fsync after `kill -9` hold. It found and fixed four real bugs, two of them present before this phase.
- Lazy open of read only files would win `tar` but broke files held open across a Mac side replace, so it was dropped.

Open:
1. **Mac side changes give no inotify events in the container.** `fs.watch`, chokidar and nodemon see them only in polling mode. OrbStack delivers them. This matters for daily dev (a watcher in a container, an editor on the Mac).
2. Memory with the stack idle at 12 CPUs / 12 GiB: Tug 3.0 to 3.1 GB against OrbStack 2.4 to 2.6 GB. Cause is memory the hypervisor counts against `tugd` outside mapped regions. Not broken down, needs root. At 4 CPUs / 8 GiB Tug uses 2.6 GB.
3. Six vmnet interfaces (vmenet1, vmenet3 to vmenet7) were left down on the Mac after the phase. Not known whether Tug or the OrbStack test stack left them.
4. More CPUs make `npm ci` slower (8.1 s at 8 and 12 against 7.5 s at 4).

## Phase 5 result: file events, x86, vmenet (2026-12-05)

Full numbers are in `bench/phase5.md`.
- Mac changes reach containers as real inotify events, about 16 ms after the change. `tugd` watches only bind mounted folders of running containers with FSEvents (IgnoreSelf, so no echo or loop), and a new virtiofs ioctl in the guest kernel compares the cached state with a fresh lookup and raises the events. `fresh.sh` passes 67 of 67, including Mac changes for native inotify, chokidar and nodemon. No cost to `npm ci`; longer cache times made it slower, so they stay short.
- x86 images run under FEX 2612, built static with three patches: 1.5 to 2 times arm64 for long running work (8 times for a Go build of many short processes) against 3.6 to 17 times under QEMU. QEMU stays as the fallback chosen at boot. Rosetta is not used: its start check is Apple's protection, and the supported path needs Virtualization.framework.
- The dead vmenet interfaces come from OrbStack: each `compose down` of a project with its own network leaves one. Tug leaves none in any tested case.

Open:
1. Hardware TSO for FEX (ACTLR_EL1 through `hv_vcpu_set_sys_reg`, plus a guest `PR_SET_MEM_MODEL` patch).
2. Done on `fix/x86-jit`: Go programs under FEX needed asynchronous preemption off. The cause was FEX delivering signals in the middle of an instruction; fixed in `guest/fex/patches`, see `bench/x86-jit.md`.
3. Items 2 and 4 of phase 4 are unchanged.

## Where the overhead comes from, and what Tug does about each

| Cost | Cause | Tug |
|---|---|---|
| Memory while nothing runs | VM and app stay up | launchd owns the Docker socket. The VM boots on the first connection and shuts down after the last container stops. Idle cost is one small daemon. |
| Memory that never comes back | Guest page cache grows, Virtualization.framework has only the traditional balloon | Guest agent drops caches and compacts when containers go idle, then the host inflates the balloon. Unverified that macOS returns ballooned pages to the host. Measure in phase 4. Apple's own `container` 1.0 still has this gap. |
| Idle CPU | Guest timer ticks, polling daemons, GUI | Tickless kernel (`NO_HZ_IDLE`), no systemd, no polling in our agent, no GUI process. |
| Boot time | Generic distro kernel and init | Own minimal kernel with everything built in and no modules. Our agent is PID 1 and starts only containerd and dockerd. Target under 1 second to a ready socket. |
| Bind mount speed | Every file call crosses the VM boundary through virtiofs | Start with the framework's virtiofs, share `/Users` at the same path. Measure `npm install` and a backend-core start. Only then decide if more is needed. This is the hardest cost to remove and OrbStack's main advantage. |
| Network | Userspace network stacks (gvisor-tap-vsock) copy every packet | Framework NAT device, which stays in the kernel. The host daemon listens on published ports on localhost and forwards to the VM address. |
| Disk space | Image file only grows | Sparse raw image on APFS with discard passed through, `fstrim` after image and volume removal. |
| x86 images | QEMU user emulation is 3 to 17 times slower | FEX through binfmt_misc, QEMU as the fallback. Rosetta needs Virtualization.framework. |
| App weight | Electron or a large GUI | One Swift daemon and a `tug` CLI. A menu bar item can come later. |

## Architecture

One shared VM on Virtualization.framework, with stock `dockerd` inside it. The host exposes its socket at `~/.tug/docker.sock` over vsock and registers a `tug` docker context.

Reasons:
- Stock dockerd gives full compatibility for free. Reimplementing the Docker API is years of work.
- One VM per container (Apple's `container` design) costs a kernel and a page cache per container, and compose networks across VMs do not work the way Docker users expect. Apple's tool is also not Docker API compatible.
- A custom VMM on Hypervisor.framework (libkrun style) allows free page reporting and tuned virtiofs, but loses supported Rosetta and costs months. Revisit only if phase 4 numbers demand it.

Parts:
- `tugd` (Swift, launchd agent): boots and stops the VM, socket activation, port forwarding, clock sync, balloon.
- `tug` (Swift CLI): `start`, `stop`, `status`, `clock`.
- Guest agent (static Go binary, PID 1): mounts, starts containerd and dockerd, takes commands over vsock (set time, drop caches, trim).
- Guest kernel: own config, plus the clock patch below.
- `tug-runc`: thin wrapper set as dockerd's default runtime, see the clock section.

## Clock

### Why Tug cannot break when the Mac's clock moves

Tug has no license, no telemetry and no update check, so it never validates a certificate itself.

OrbStack's failure is reported in [orbstack/orbstack#2520](https://github.com/orbstack/orbstack/issues/2520) (open, no reply from the maintainers). The reporter moved the Mac's time more than a week ahead and restarted OrbStack so containers would pick up the new time. OrbStack then showed a license validation error and became unusable. Three things to take from it:
- The license check depends on the host clock. Tug has no such check.
- They had to restart OrbStack for the new time to reach containers. Tug pushes the new time to the guest live.
- They rejected libfaketime because services on different clocks break each other (auth tokens look expired). So a clock must be settable for a whole compose project in one step, not only per container.

One limit stays: with the Mac's clock far in the past, registry certificates look "not yet valid" and `docker pull` fails, same as a browser would. Later option: keep the VM on true time, tracked by `tugd` from the monotonic clock, and apply the Mac's offset per container using the mechanism below. Do this only after that mechanism is proven for every container.

### Default: follow the Mac

The guest reads the host's wall time from the virtual RTC at boot. After that it does not follow host clock changes or sleep. `tugd` listens for `NSSystemClockDidChange` and wake, and sends the new time to the guest agent, which calls `clock_settime`.

### Per container clock

Linux time namespaces cover only `CLOCK_MONOTONIC` and `CLOCK_BOOTTIME`. Upstream left out `CLOCK_REALTIME` because of NTP and semantics questions that a dev tool does not have.

Options:
- libfaketime through `LD_PRELOAD`. Rejected. It does nothing for static binaries (Go), needs glibc and musl builds, and breaks in subtle ways.
- A second VM for shifted containers. Rejected. Correct for everything, but those containers leave the shared Docker daemon, so compose networks and `docker ps` split.
- **Chosen: patch our kernel so a time namespace also carries a `CLOCK_REALTIME` offset.** We ship our own kernel anyway. A process in a non-root time namespace already goes through the time namespace path in the vDSO, which adds per-clock offsets, so the vDSO part is an extra offset entry. The syscall side needs the same offset in `clock_gettime`, `gettimeofday`, and absolute realtime timers (`timerfd`, `clock_nanosleep`). Unverified. Read the timens code of the chosen kernel version first.

How the user sets it:
- `docker run --label tug.clock=2026-01-01T09:00:00 ...` or `tug.clock=-30d`, and the same label in compose. No label means the Mac's clock.
- `tug-runc` reads the label from the OCI bundle, adds a time namespace and the offset to `config.json`, then execs `runc`. Dockerd itself never creates time namespaces, so the wrapper is needed.
- `tug clock --project <compose project> <time>` sets every container of a compose project to the same offset in one step, using the `com.docker.compose.project` label Docker already sets. This is the main use case from issue 2520.
- `tug clock <container> <time>` changes a running container. This needs the patched kernel to accept offset writes after start, which upstream forbids.

Known limits to state in the docs: file timestamps stay on VM time, and a shifted container that calls outside HTTPS services will fail certificate checks.

## Phases

Each phase ends with a measured result. Stop and rethink if a spike fails.

0. **Baseline.** Measure OrbStack with the user's real stack: memory footprint (`footprint`, not RSS), idle CPU and wakeups (`powermetrics`), cold start to ready socket, `npm install` on a bind mount, pgbench, iperf host to container. Save numbers in `bench/baseline.md`.
1. **Boot spike.** Swift program boots a VM with our kernel and a minimal rootfs with dockerd. Socket over vsock. `docker run hello-world` passes. Record boot time and idle footprint. In the same spike, fill guest memory, free it, inflate the balloon and check with `vmmap --summary` that the host gets the pages back. If it does not, the Virtualization.framework choice is in question, so report before going on. Also run the `npm ci` bind mount benchmark on the framework's virtiofs.
2. **Clock spike.** Kernel patch plus `tug-runc`. Pass: `date` in a labelled alpine container, a static Go binary, and `node -e "console.log(new Date())"` all show the shifted time while an unlabelled container shows host time. If the patch turns out large or unstable, come back to the user before going further.
3. **Daemon.** launchd socket activation, stop when idle, host clock follow, `/Users` share, published ports on localhost, Rosetta. Pass: the user's `core_dev_setup` compose file comes up unchanged and backend-core connects.
4. **Give back resources.** Balloon and cache drop, discard and trim. Rerun phase 0 benchmarks and compare.
5. **CLI and polish.** `tug` commands, docker context install, migration of volumes from OrbStack.

Skipped on purpose: Kubernetes, Linux machines, GUI, Intel Macs, custom VMM, custom file sharing. Add when the user asks or numbers force it.

## Phase 4: bind mount speed

Sources and details are in `research/bind-mounts.md`. Needs libkrun built from source (the repo moved to github.com/libkrun/libkrun; main has cache settings that 1.19.8 lacks). Try in this order, one at a time, and rerun `npm ci`, `find` and `tar` after each so every change has its own number:
1. Cut per-request latency: libkrun's synchronous queues (PR 933), and a guest kernel patch that spins briefly before sleeping on non read/write requests.
2. Remove the FLUSH round trip on every close (answer ENOSYS once, or set FOPEN_NOFLUSH).
3. Cut the per-file ownership xattr cost (libkrun PR 982 or fixed owner mode, PR 945).
4. Cache negative lookups (reply nodeid 0 with a timeout).
5. Then: keep the guest page cache across opens, longer timeouts with invalidation, no-open for reads.

Skip for this workload: DAX, FUSE passthrough, more queues, writeback cache alone.

Rules for the phase: an edit on the Mac must show in the container within 1 s, including for programs that poll `stat`. Measure round trip time with `strace -c -w` or tracing. Phase 2's `strace -c` showed CPU time, not waiting.

## Phase 4 addition: fast x86 images

Do this with the libkrun source build that bind mount work needs anyway. Try in this order and measure each against QEMU with the phase 2 tests:
1. Rosetta. It is Apple's closed binary at `/Library/Apple/usr/libexec/oah/RosettaLinux/rosetta`, already on the Mac, and it is a Linux program. Share that folder into the guest over virtiofs and register it with binfmt_misc. Unverified from reading: the binary checks it runs under Apple's framework through an ioctl on its own file, which our virtiofs server would have to answer, and it wants the CPU's x86 memory ordering mode (TSO) turned on for the guest. Read https://tnk4on.github.io/libkrun-rosetta/ first, it covers both the technical and the licence side.
2. FEX-Emu, an open source x86 translator, if Rosetta cannot be made to work or its licence rules it out.

Evidence it works, checked on this Mac 2026-12-04: OrbStack 2.2.5 runs Rosetta without Apple's framework running the VM. No `com.apple.Virtualization` process exists while it runs, its helper carries the `com.apple.security.hypervisor` entitlement, its guest has `rosetta` registered in binfmt_misc, and its binary contains the source path `src/devices/src/virtio/fs/rosetta.rs`. That path is libkrun's source layout, so OrbStack's VM monitor looks like a libkrun derivative whose virtiofs device handles Rosetta. This is the same change Tug needs.

Licence note for the user to decide: Apple licenses Rosetta for Linux for use through its own framework. Using it on your own Mac is one thing, shipping Tug to others with it is another.

## Daily-use trial result (2026-12-05)

The user's real compose file (`~/Desktop/PB/backend-core/docker/dev-setup.docker-compose.yaml`) ran on Tug against a clone of their Postgres data in `trial/pgdata`. Their real data folder is a bind mount on the Mac and was never touched. Verdict: usable, with caveats. All 81 table counts across 10 databases matched OrbStack exactly, `pg_amcheck` was clean, and after `kill -9` of `tugd` mid-write the stack was back in about 8 s with data intact. Cold start of the stopped stack: Postgres accepting connections in 1.18 s.

To fix, most severe first:
1. **Memory not handed back, idle CPU high.** With the stack idle after real load, `tugd` held 4.3 to 4.5 GB for 10 minutes (guest used 1.07 GB) and 8 to 21% of a core. Benchmarks had shown 2.6 GB and 5 to 7%. Reproduce with `trial/dc.sh up -d`, then pg_dump, pgbench, Kafka load and a build, then idle.
2. **`tug clock` needs a label on every container.** The user's compose file has none, so `tug clock --project core_dev_setup -30d` fails on day one. Fix: put every container in a time namespace by default (phase 2 measured no cost for that), keep a label only to opt out or to set a start offset.
3. **`tug install` fails when `tug` is run by name from PATH.** It looks for `tugd` next to the current directory, not next to the binary.
4. vmnet interfaces outlived `tugd` by about 3 s once (README says 1 s). Harmless.
5. `docker buildx ls` under the `tug` context errors about `/var/run/docker.sock`, because the `default` context points at a socket that does not exist.

Pointing Tug at the real pgdata would add the ownership xattr to all of its roughly 14,000 files. Not done. See `trial/HOW_TO_SWITCH.md`.

## Stack test results (2026-12-06)

Details and reproductions: `trial/stacks/data/findings.md` and `trial/stacks/lang/findings.md`.

Passing: ten languages on arm64 (Java, Python, Go, Node, C, C++, Rust, PHP, Ruby, .NET) with CRUD and stress; Postgres, MySQL, MariaDB, MongoDB, Redis, Valkey, Kafka, RabbitMQ, Elasticsearch (single node), ClickHouse, Cassandra, NATS, etcd, MinIO, Memcached on volume and bind mount, with no acknowledged write lost in any kill test; resource limits, Docker-in-Docker, buildx multi-platform, compose features, Testcontainers from the Mac.

Fix batch A (stability and defaults, branch `fix/trial-stability`): memory and idle CPU after real load, open file limit 1024, `vm.max_map_count`, IPv6 forwarding, disk image never trims, read-ahead, the `fuse_ilookup` kernel warning in our patch, ports bound to 127.0.0.1 inside the VM too, `host.docker.internal`, `tug clock` on unlabelled containers, `tug install` from PATH, whether fsync on a bind mount reaches the Mac disk.

Done and merged (`bench/fix-batch-a.md`), with two exceptions: the memory target was only partly met, and `host.docker.internal` does not reach Mac servers bound to 127.0.0.1 only. IPv6 works between containers, not to the internet. An fsync on a bind mount does reach the Mac disk, so nothing was changed there.

Fix batch B (after A):
1. Done. ScyllaDB segfaults when its commitlog is on a bind mount (works on a volume). Cause: `statfs` reported 1 MiB blocks. Now 4 KiB.
2. Done. Non-root image users cannot write a normal Mac folder on a bind mount (Kafka, Elasticsearch, Cassandra, MinIO, RabbitMQ need `chmod 777`). Files now belong to whoever looks, as on OrbStack.
3. Done, one item open. x86 under FEX: Java 21 crashes intermittently, hangs after a crash and grows memory until OOM (stable with `-XX:TieredStopAtLevel=1`); .NET 8 is unusable; Python hung once. Node is fine. Needs QEMU measured on the same tests, a per-container way to choose the translator, and a decision on the default. Root causes found and fixed on `fix/x86-jit` (`bench/x86-jit.md`): FEX missed writes to code it had translated and delivered signals mid-instruction. Java and .NET pass their 10 minute soaks without a crash. Open: FEX's own memory for a JVM still rises slowly. A container picks its translator with the `tug.x86` label, and FEX stays the default.
4. Done. Document: clock jumps expire Redis TTL keys and trigger Kafka retention, Postgres timed checkpoints stall after a reset from a forward jump, SQLite WAL shared between a Mac process and a container corrupts, MySQL on a bind mount does not see the Mac's case-insensitive filesystem.

## Status 2026-12-07

Full numbers are in `bench/final-benchmarks.md`. Written on an M4 Pro, 24 GB, macOS 27.0.1.

### Merged into integration/stable and installed

The branches `fix/trial-stability` (batches A and B), `fix/x86-jit`, `fix/memory-return`, `perf/bind-and-net`, `feat/gui-prototype` and `feat/gui-engine` are all in `integration/stable`. The final benchmarks ran on the installed build at 5328c30. Every later commit touches only the app and the docs.

- **Stability and defaults** (`bench/fix-batch-a.md`, `bench/fix-batch-b.md`). Memory and disk space come back after load, Docker's usual limits ship in the guest, ports are published as in stock Docker, `tug clock` moves any container, `tug install` works from PATH, and the `fuse_ilookup` kernel warning is gone. Bind mounted Mac files belong to whoever looks, so non-root images need no `chmod 777`. `statfs` reports 4 KiB blocks, which fixed ScyllaDB.
- **x86 under FEX** (`bench/x86-jit.md`). Four defects in FEX 2612, patched in `guest/fex/patches` 0004 to 0007: code decoded before its page was protected, writable mappings made late, signals delivered in the middle of an instruction, and replaced code buffers never freed. The Go workaround is gone. 10 minute soaks: Java 114 cycles with no crash (before: 1 fatal start in 8), .NET 137 cycles with no crash (before: 59 crashes in 102 cycles), Go 67 cycles with async preemption on. 12 of 12 reproducers pass. The cost is 3.5% on the node benchmark and 4.5% on a shell loop. FEX stays the default and `tug.x86=qemu` is the per-container way out.
- **Memory hand-back** (`bench/memory-return.md`). The Mac charged `tugd` twice for pages libkrun had touched, so `tugd` now reports each page once. The guest hands back blocks of 128 KiB, compacts sooner and no longer boots a 64 MiB bounce buffer. A write to `memory.reclaim` that returned EAGAIN used to park the hand-back loop for good, and now it does not. Busy bind mounts count as work, so a running `tar` keeps its file cache. Footprint sits 0.33 to 0.39 GB above what the guest uses and does not drift over 160 minutes.
- **Bind mount and network speed** (`bench/perf-bind-net.md`). Mac calls in one `npm ci` fell from 18.3 to 8.9 per file. A relayed connection that has moved 1 MiB goes to a TCP link: Mac to container into `nc` went from 5.6 to 21 to 24 Gbit/s. libkrun patch 0021 delivers vsock packets to the guest in order.
- **App with a real engine connection.** The app talks to `tugd` and Docker through a versioned JSON control format, and the Demo menu switches between the live engine and the demo one. It shows connecting, a failed start and an older `tugd`, reads Docker's streamed replies, and has a new sidebar and screenshots against a real engine.

### Against OrbStack

Tug at 4 CPUs and 8 GiB, OrbStack 2.2.5 at 12 CPUs and 12 GiB.

- **Ahead.** Container start 0.117 s against 0.242 s. Idle footprint 460 MB against 1243 MB. Loaded stack after 5, 10 and 25 minutes idle, 28 to 30% lower. Memory left after a 4 GiB allocation about 0.5 GB against 1.0 GB. VM CPU with the stack idle 7.4% against 9.45%. `find` on a bind mount 23% faster. Volume `pgbench` 18,794 tps against 5,463, fio 4k random write 237k against 90k IOPS. Container to container 1 stream 26% faster. The project clock passes.
- **Level.** Memory hand-back speed after a 4 GiB allocation. Container to container with 4 streams. `npm ci` on a bind mount after idle.
- **Behind.** `npm ci` on a bind mount 6.74 s against 6.13 s (10%). First `tar` 3.65 s against 1.79 s, warm `tar` 31%. Footprint 2 minutes after load, 3398 MB against 2412 MB (41%). First `pg_dumpall` after 25 idle minutes 87%. Mac to container and container to Mac, 1 stream, 15 to 31%. `ab -c 1` 0.371 ms against 0.257 ms, `ab -c 16` 32%. `docker ps` 29.0 ms against 16.3 ms. Cold start about 0.96 s for a first command after idle, against 0.24 s warm. `dd` direct write 71% and reads 26 to 41%. x86 under FEX 7 to 15% slower than Rosetta.

Every timing is provisional: the Mac was busy (load 2 to 7) during the run. Memory footprints hardly depend on load and stand as they are. The rows that need a quiet rerun, as the report names them:
1. `npm ci`, `find`, `tar`, and the 8 and 12 vCPU runs (one run each).
2. Disk and `pgbench`, network throughput and latency, `ab -c 1` most of all.
3. The 12 CPU and 12 GiB loaded stack, 25 minutes and 3 rounds, with a third OrbStack round (two so far).
4. Container start, pooled medians.
5. Idle CPU.

### Open issues

- [ ] Memory hand-back is late: the footprint is still 3.4 GB 2 minutes after the load and drops to 1.8 GB by minute 4. The cache rule for busy bind mounts holds the cache until the first quiet minute.
- [ ] First read on bind mounts is 1.5 to 2 times slower than OrbStack, warm `tar` about 30% and `npm ci` about 10%. More vCPUs do not help `npm ci` (4 to 6% slower at 8 and 12).
- [ ] Disk flush is a plain `fsync` (`KRUN_SYNC_RELAXED`). It is safe when the VM crashes and can lose the last commits on power loss. Plan: measure `F_BARRIERFSYNC` and make it the default if the cost is small, and add a `full` setting mapped to `KRUN_SYNC_FULL`.
- [ ] A container that restarts in a loop blocks idle stop. `guest/agent/cmd/tug-agent/watch.go` should watch stop events as well as start and die.
- [ ] Relays get stuck after aborted clients (libkrun vsock credit). Patch 0021 cut it from 17 to 31 stuck relays per round to 5 to 8. Not closed.
- [ ] Mac to container single stream throughput and published port latency are behind OrbStack.
- [ ] FEX memory creeps under a JVM, and x86 is 7 to 15% slower than Rosetta.
- [ ] `host.docker.internal` does not reach servers bound to 127.0.0.1 only. No IPv6 to the internet. Cold `docker ps` takes about 1 s.
- [ ] Untested: a real Mac clock change, Start Engine from the app, the Terminal and Open in Browser buttons, and a 3 hour idle run on the installed build.

### Next, in order

1. A fix batch for the list above.
2. A quiet benchmark rerun of the rows above, plus the 3 hour idle run.
3. A small job so scripts and tools can drive Tug: a short doc of commands and their JSON output, `tug status --json`, exit codes, and `tug doctor`. It is step 2 of "Order of work from here". Done on `feat/scriptable-cli`: `tug status --json`, exit codes 0 to 3, `tug doctor [--json]`, `AGENTS.md`, and container creates that bind an existing Mac path outside `/Users` fail with a Docker error.
4. The GPU experiment, then the Linux plan in `research/linux-gui-plan.md` (see "Parked for last").

## Order of work from here (set by the user 2026-12-05)

1. **Stable and usable first.** Fix what the daily-use trial finds (`trial/REPORT.md`). Nothing else starts until the user's real stack runs on Tug without workarounds.
2. **Agent friendliness, before any GUI work.**
   - `--json` on `tug status` and `tug clock`, and a way to read one container's clock.
   - Non-zero exit codes on wrong usage and on errors (today `tug clock` with no arguments prints help and exits 0), with error messages that say what to run next.
   - Help per command, and `tug logs` or `tug doctor` so nobody has to know about `~/.tug/tugd.log`.
   - A short `AGENTS.md` or README section: commands, their JSON output, the `tug.clock` label, where logs are.
   - An MCP server only if the user asks. Docker is the interface, and a CLI with JSON covers the rest.
3. **Then the parked items below.**

## Parked for last

Asked for by the user on 2026-12-04, not to be started until the Docker side is stable:
- Full Linux VMs with a display.
- Linux apps shown as native macOS windows, the way WSL does on Windows.
- A GUI for Tug.

Nothing in earlier phases should block these. libkrun already has a virtio-gpu device, which is the likely base for both display items.

### Plan for Linux machines, desktop VMs and app windows (2026-12-06)

Full plan: `research/linux-gui-plan.md`. Facts and sources: `research/linux-gui.md`. Not started. It runs after the GUI app.

- Desktop VMs (`tug vm`): Apple's Virtualization.framework, one helper app per VM, software rendering. Closing the window suspends the VM to disk.
- Machines (`tug machine`): system containers with systemd inside the shared VM, headless.
- App windows (`tug app run`, label `tug.gui`): a headless Wayland compositor in the guest, a Swift window host on the Mac, own protocol over vsock.
- A shifted clock for VMs is optional and left out of the first version. A VM must not break when the Mac's clock changes.
- Phases: 0 spikes (8 agent-hours), 1 desktop VMs (20), 2 machines (30), 3 app windows (85), 4 launchers, sound, clipboard, input (40), 5 shared-memory pixels (24), 6 GPU spike then build (12, then 40 to 80), 7 Machines section in the app (12).
- Open with the user: the two names, software rendering first, the order, Cmd as Ctrl, Rosetta in VMs, a temporary Cocoa-Way install for the reference session.

## Sources

- https://docs.orbstack.dev/architecture
- https://orbstack.dev/blog/fast-filesystem
- https://docs.orbstack.dev/faq
- https://github.com/apple/containerization
- https://cloudnativenow.com/features/apple-ships-stable-1-0-of-its-native-container-tool-for-macos/
- https://www.man7.org/linux/man-pages/man7/time_namespaces.7.html
- https://lkml.iu.edu/hypermail/linux/kernel/2010.3/10600.html
- https://github.com/containers/libkrun
