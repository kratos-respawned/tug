# Fix batch A: stability and defaults (2026-12-06)

Branch `fix/trial-stability`. M4 Pro, macOS 27.0.1, Tug VM at 4 CPUs and 8 GiB, the user's compose stack (7 containers) on the trial copy of their Postgres data. Raw output is in `bench/tmp/fixa/` (not committed). Scripts are in `bench/scripts/tug/`.

## 1. Memory not handed back, idle CPU

### How it was measured

`bench/scripts/tug/stack_load_idle.sh <out>` brings the stack up with `trial/dc.sh up -d`, runs the trial's load (pg_dumpall of every database, pgbench `-i -s 20` then `-c 8 -T 60` on the `tug_trial` scratch database, Kafka 10,000 messages of 1 KB produced and consumed, `docker build --no-cache` of `trial/nodeapp`), then samples every 15 s for 10 minutes: `phys_footprint` from `footprint -p`, the guest RAM resident in tugd's own map from `vmmap --summary`, guest `/proc/meminfo`, and tugd CPU from `ps -o time`. Each run starts from a freshly booted VM.

### Root cause

Three things, measured one at a time:

1. **Free memory in pieces too small to give back.** libkrun gives guest memory back only by replacing whole 2 MiB blocks, and Linux reports free memory only in blocks of that size. After real load the free memory sits between pages still in use. After 2 h 21 min idle with the stack running: 6.5 GB free in the guest, but only 0.7 GB of it in free 2 MiB blocks (`/proc/buddyinfo`). `/proc/kpageflags` showed 2,383 partly used 2 MiB blocks holding 262,718 pages, mostly anonymous pages. One `compact_memory` moved 312k pages and took the footprint from 9.9 GB to 6.9 GB. Even after dropping caches and compacting, 893 blocks stayed pinned by about 28 pages each (slab, page tables, a few anonymous pages).
2. **The agent's cache hand-back never ran.** It read `/sys/fs/cgroup/memory.stat`, which on the root cgroup counts only pages charged to the root itself (124 KB anonymous, 1.5 MB file while the guest had 415 MB cached), so the amount was always under its 64 MB floor. This was true before this batch too.
3. **macOS charges a guest page twice when both the guest and libkrun touched it.** `phys_footprint` counts a page once for the hypervisor's mapping and once for tugd's own mapping. tugd's own mapping is what `vmmap` reports as resident. Measured on an idle VM: holding 2 GB of anonymous memory in a container raised footprint by 1.75 GB while vmmap resident rose 0.1 GB; writing and reading 2 GB on a volume raised footprint by 3.9 GB and resident by 2.0 GB. libkrun touches a page whenever it does I/O into it (disk reads, bind mount reads, network), so after I/O-heavy load most of the page cache, and memory later reused from it, is charged twice. It is accounting, not memory: stopping the VM at 6.4 GB footprint and 2.7 GB resident freed 3.29 GB system-wide (`vm_stat` free pages before and after). Activity Monitor shows the footprint.

Idle CPU, split with `bench/scripts/tug/thread_cpu.sh 30` (CPU per tugd thread) and a guest-side sample of `/proc/<pid>/stat` and `/proc/stat` over 30 s, stack idle after load, before the fix:

| Where | % of one core |
|---|---|
| tugd vCPU threads (all guest work plus exits) | 6.7 |
| tugd block worker (container disk I/O) | 0.37 |
| tugd other threads, port forwarders, folder watcher | under 0.05 |
| In the guest: Kafka JVM | 1.63 |
| RabbitMQ | 0.50 |
| Redis (AOF fsync each second) | 0.23 |
| containerd, dockerd, shims | 0.35 |
| tug-agent | 0.00 |
| guest softirq | 1.0 |

The guest is 4.3% busy and the vCPU threads use 6.7%; the difference is the cost of exits (timer interrupts 421/s, IPIs, 72 disk interrupts/s). `rcupdate.rcu_expedited=1` adds 70 to 130 function call IPIs per second, but flipping it at runtime made no measurable difference to tugd's CPU (6.6 to 7.6% either way), and it saves about 0.1 s per container start, so it stays. Tug's own share (tugd threads other than vCPUs, tug-agent, the port forwarders and folder watcher) is under 0.5% of a core. The rest is the containers and the cost of running them in a VM. The trial's 8 to 21% matches: the mean over 10 idle minutes was 8.0 to 8.3% with peaks of 18.6% while Kafka and pgAdmin did periodic work.

### Fix

- vendor/libkrun patch `0012-balloon-smaller-reclaim-blocks.patch`: reclaim blocks of 512 KiB instead of 2 MiB (16,384 mappings for 8 GiB), and tugd boots the guest with `page_reporting.page_reporting_order=7`, so free memory in 512 KiB pieces goes back.
- Guest agent (`housekeeping.go`, `memory.go`, `trim.go`): once a minute it gives back cold page cache (now read from `/proc/meminfo`), compacts memory when more than 256 MB has scattered into pieces too small to give back since the last compaction, and in a quiet minute (the data disk moved less than 64 MiB; the idle stack moves 24 MiB a minute) gives back all page cache no process maps, then trims the data disk.

### Numbers

`bash bench/scripts/tug/stack_load_idle.sh bench/tmp/fixa/<run>.txt`, three runs each, each from a freshly booted VM. Footprint is `phys_footprint` in MB; guest used is `MemTotal - MemAvailable` from the guest's `/proc/meminfo`, which includes every container.

| | Footprint at 15 s | at 2 min | at 10 min | Guest used at 10 min | tugd CPU, mean of 10 idle min | max |
|---|---|---|---|---|---|---|
| Before, run 1 | 4190 | 4184 | 4163 | 1.31 GB | 8.3% | 18.5% |
| Before, run 2 | 4275 | 4271 | 4263 | 1.32 GB | 8.1% | 18.2% |
| Before, run 3 | 4211 | 4221 | 4212 | 1.32 GB | 8.0% | 18.6% |
| After, run 1 | 3649 | 3462 | 3456 | 1.34 GB | 8.3% | 21.9% |
| After, run 2 | 3680 | 3618 | 3610 | 1.35 GB | 7.6% | 16.7% |
| After, run 3 | 3707 | 3502 | 3514 | 1.36 GB | 7.3% | 20.6% |

pgbench during the load: before 14655, 13565, 13888 tps; after 13315, 13388, 13455 tps.

The footprint after load is 0.6 to 0.75 GB lower and stops moving within 2 minutes. The target, footprint within 0.5 GB of what the guest uses, is **not met**: at 10 minutes the footprint is 2.1 to 2.3 GB above guest used. Where that 2.2 GB is, measured at the end of run 3:

- About 1.1 to 1.2 GB is the double count from cause 3: `vmmap` shows 1.1 to 1.2 GB of guest RAM resident in tugd's own mapping, and those pages are also mapped for the guest. This is accounting and does not take memory from other apps, but Activity Monitor shows it.
- About 0.56 GB is free guest memory in pieces smaller than 512 KiB (`/proc/buddyinfo`: 8418, 14348, 6669, 3499, 1042, 698 and 214 free blocks of order 0 to 6), which the Mac cannot get back. Compaction runs again only after another 256 MB has scattered, so a few hundred MB stays.
- The rest is the guest kernel itself, page tables and slab, which are not in "used".

Not measured: a multi-hour idle with the new build. Before the fix the footprint kept growing with time (9.7 to 9.9 GB after 2 h 21 min idle); the compaction loop is what should stop that, and it has only been watched for 10 minutes per run.

Dropping the double count would need libkrun to unmap its own view of a page after I/O (or do I/O through a separate mapping). That is a change to libkrun's memory model and is not in this batch.

CPU: the idle split above did not change. Mean idle tugd CPU went from 8.0 to 8.3% to 7.3 to 8.3%, the same within noise. Tug's own part was already under 0.5% of a core; the rest is the containers (Kafka's JVM is the largest) and the VM exits they cause.

## 2. Guest defaults

Root cause: the guest init starts dockerd with the kernel's defaults (nofile 1024/4096, `vm.max_map_count` 65530, `vm.overcommit_memory` 0, inotify 128 instances and 65046 watches, IPv6 forwarding off) and virtio disks report `rotational=1` and `read_ahead_kb=8192`. dockerd ran in the root cgroup, which has no `memory.swap.max`, and that file in dockerd's own cgroup is what Docker checks (moby `pkg/sysinfo/cgroup2_linux.go`, `getSwapLimitV2`), so every `--memory` run warned.

Fix, all in the boot path so they hold across VM restarts: `guest/rootfs/files/etc/tug/boot` sets the sysctls and disk queues and makes `/sys/fs/cgroup/tug`; init now starts the agent through `guest/rootfs/files/etc/tug/agent`, which raises nofile to 1048576 and moves the agent, and so containerd and dockerd, into that cgroup.

Values chosen. Read from OrbStack's VM through a `tugbuild-sysctl` container: `vm.max_map_count` 262144, `vm.overcommit_memory` 1, `fs.inotify.max_user_instances` 1048576, `fs.inotify.max_user_watches` 1048576, container nofile 20480 soft / 1048576 hard. Docker Desktop's LinuxKit (`pkg/sysctl/etc/sysctl.d/00-linuxkit.conf`): 262144, 1, watches 524288, instances not set. Tug ships OrbStack's overcommit and inotify values, nofile 1048576/1048576 as asked, and `vm.max_map_count` 1048576, Fedora's default since 39 and Arch's, because Cassandra asks for 1048575 and it costs nothing until a process maps that much. Disks: `rotational=0` and `read_ahead_kb=1024`, chosen by measurement below. OrbStack ships 1 and 8192 on its virtio disks.

`bash bench/scripts/tug/batch_a_checks.sh`, before and after:

| Check | Before | After |
|---|---|---|
| `ulimit -n` soft and hard in a container | 1024 4096 | 1048576 1048576 |
| `vm.max_map_count` | 65530 | 1048576 |
| `vm.overcommit_memory` | 0 | 1 |
| `fs.inotify.max_user_instances`, `max_user_watches` | 128, 65046 | 1048576, 1048576 |
| VM `net.ipv6.conf.all.forwarding` | 0 | 1 |
| vda and vdb `rotational`, `read_ahead_kb` | 1, 8192 | 0, 1024 |
| swap limit WARNING on `docker run --memory 64m` | 1 | 0 |
| `docker network create --ipv6 --subnet fd00:dead:beef::/64` | fails | works, containers ping each other over IPv6 |

All values come from the boot script and the agent's start script, so a VM restart sets them again; the checks above ran after several restarts.

IPv6: `docker network create --ipv6 --subnet fd00:dead:beef::/64` works and containers on it reach each other over IPv6. IPv6 egress to the internet does not work (`ping -6 2001:4860:4860::8888` gets no answer): the VM's vmnet link has no IPv6 route out. Documented in the README.

Disk space, `bash bench/scripts/tug/fill_delete_wait.sh` (3 GB written in a volume, deleted, data.img's real size every 15 s):

| | Before | After |
|---|---|---|
| data.img at start | 26.02 GB | 20.50 GB (the first quiet minutes after boot trimmed space freed earlier) |
| after writing 3 GB | 27.97 GB | 23.65 GB |
| 0 to 105 s after the delete | 27.97 GB | 23.65 GB |
| 120 s after the delete | 27.97 GB | 20.48 GB |
| 150 s after the delete | 27.97 GB | 20.48 GB |

The trim waits for a quiet minute, so space comes back 1 to 2 minutes after writing stops. `discard` was not used: the agent's periodic FITRIM is enough and costs nothing while containers write.

Disk speed, `bash bench/scripts/tug/disk_speed.sh` (guest cache dropped before each read; the Mac's own cache still holds data.img, so this is the path a real cold read takes from the Mac's cache):

| | Before (rotational 1, read-ahead 8192) | After (rotational 0, read-ahead 1024) |
|---|---|---|
| pgbench `-S -c 8 -T 15`, scale 50, guest cache dropped | 250509, 241816, 239287 tps | 229872, 240999, 234180 tps (measured at read-ahead 128) |
| pgbench tpcb `-c 8 -T 15` | 19853, 20503, 18651 tps | 21427, 22251, 20413 tps (at 128) |
| 2 GB sequential read, 1 MiB blocks | 0.197, 0.192, 0.122 s | 0.155, 0.125, 0.128 s |
| 80 MB sequential read, 4 KiB blocks | 0.0088, 0.0084, 0.0088 s | 0.0084, 0.0087, 0.0085 s |

The first try used 128 KiB of read-ahead, the kernel's default for a non-rotating disk. It made the 4 KiB sequential read 1.6 times slower (0.0138 to 0.0148 s), so read-ahead was measured at runtime at 128, 512, 1024 and 8192 (`bench/tmp/fixa/readahead.txt`): 0.0139, 0.0095, 0.0085 and 0.0083 s. 1024 is as fast as 8192 and reads less ahead on random access, so it ships. pgbench select-only at 128 was 3.5% below the old mean, within the run to run spread; tpcb was 9% higher.

## 3. Kernel WARNING in Tug's FUSE patch

Root cause: `fuse_host_report` called `fuse_ilookup()`, which warns unless the caller holds `fc->killsb`. It runs only when a cached name now points at a different node id, which happens whenever the Mac replaces or re-creates a watched file. The false IN_CREATE had two causes: the snapshot step expires the cached dentry, the following `dput` drops it and its inode, and the next lookup gets a new node id, so the kernel took the same file for a new one; and a file the guest had never looked up has no cached state at all.

Fix (`guest/kernel/patches/fuse-report-host-changes.patch`, Tug's own patch): take `fc->killsb` around `fuse_ilookup`; carry the host inode number in the cached state and compare files by it (the ioctl struct grows 8 bytes, `guest/agent/hostchange` follows); a new `FUSE_HOST_CHANGE_EXISTED` flag, set by tugd for a file event that FSEvents does not mark as created or renamed (a created mark on a file born more than 5 s ago is dropped, since FSEvents keeps it on later events), reports IN_MODIFY and IN_CLOSE_WRITE for a file the guest never looked up.

`bash bench/scripts/tug/watch_stress.sh 60` (inotifywait -m -r in a container on a bind mount; the Mac appends, saves by rename, deletes and re-creates files and renames folders in a loop while a second container writes, renames and deletes in the same folder):

| | Before | After |
|---|---|---|
| Append on the Mac to a file the container never touched | `CREATE`, `MODIFY`, `CLOSE_WRITE` | `MODIFY`, `CLOSE_WRITE` |
| Three appends 2 s apart to a file made more than 5 s earlier | (not run) | `MODIFY`, `CLOSE_WRITE` three times |
| New file, then two appends | | `CREATE`, `MODIFY`, `CLOSE_WRITE`, then `MODIFY`, `CLOSE_WRITE` twice |
| Stress rounds on the Mac, events seen | 3700 rounds in 40 s, 532109 events | 5771 rounds in 60 s, 809941 events |
| `/proc/sys/kernel/tainted` | 512 | 0 |
| `WARNING` lines in the guest log | 1085 | 0 |

After the whole regression gate below (fresh.sh, bind_bench.sh, the trial stack, a kill -9 of tugd), the guest log had no WARNING or call trace and `tainted` was 0.

A file the Mac creates and then writes within 5 s still gets `IN_CREATE` on each of those writes, because FSEvents keeps its created mark and the kernel has not seen the file yet. That matches what a watcher would see on Linux for a new file written in pieces.

## 4. Ports and host access

Root cause: `guest/rootfs/files/etc/docker/daemon.json` set `"ip": "127.0.0.1"`, so dockerd bound every published port without an address to loopback inside the VM, where nothing but the agent could reach it, and tugd opened only 127.0.0.1 on the Mac. No container saw a `host.docker.internal` entry.

Fix: dockerd binds stock again (0.0.0.0 and :: in the VM). The guest agent decides the Mac address: a port bound to 0.0.0.0 or :: opens on the Mac on 127.0.0.1 or ::1, unless the container's own `hostconfig.json` asked for that address, or `"portsOnAllAddresses": true` is set (passed to the guest as `tug.ports=all`). The agent reads dockerd's file instead of asking dockerd, which holds the container's lock while it starts the proxy. tug-runc adds `host.docker.internal` and `gateway.docker.internal`, pointing at the Mac's end of the VM network, to each container's hosts file at `runc start`, after dockerd has written it for the last time.

Host servers: a Mac server bound to 0.0.0.0 answers at `host.docker.internal`; one bound only to 127.0.0.1 does not, because the connection reaches the Mac on the vmnet interface, not on loopback. OrbStack points `host.docker.internal` at an address its own process forwards to the Mac's loopback. The same in Tug needs a listener in the guest for every port (an nftables redirect plus the original destination), a guest to host vsock path that libkrun does not set up today, and a dialer in tugd limited to loopback. That is more than a small relay, so it is not built in this batch.

`--network=host` ports are on the VM address, documented in the README.

`bash bench/scripts/tug/batch_a_checks.sh`, ports part, LAN address 192.168.1.12:

| | Before | After |
|---|---|---|
| `-p 18213:80` at Mac 127.0.0.1 | answers | answers |
| `-p 18213:80` at Mac ::1 | no answer | answers |
| `-p 18213:80` at the Mac's LAN address | no answer | no answer |
| `-p 0.0.0.0:18214:80` at the LAN address | answers | answers |
| `-p 18213:80` from another container at 172.17.0.1 | refused | answers |
| `-p 18300:9000/udp` at 127.0.0.1, at the LAN address | | answers, nothing |
| `-p 0.0.0.0:18300:9000/udp` at the LAN address | | answers |
| `-p [::]:18216:80` at ::1, at the LAN IPv4 address | | 200, no answer (an IPv6 socket, as with Docker on Linux) |
| `"portsOnAllAddresses": true`, `-p 18217:80` at the LAN address, at 127.0.0.1 | | 200, 200 (config removed again afterwards) |
| `host.docker.internal` in a container without `--add-host` | bad address | 192.168.205.1, also `gateway.docker.internal` |
| Mac server on 0.0.0.0:18999, on 127.0.0.1:18998, from a container | | answers, refused |

## 5. `tug clock` on any container

Root cause: `tug clock` refused any container without a `tug.clock` label. dockerd 29 already puts every container, `--pid=host` and `--privileged` ones included, in a new time namespace with no offset (the OCI config it hands to the runtime lists `{"type":"time"}`), so an unlabelled container could have been moved all along.

Fix: `tug clock` moves any container that has a time namespace of its own, decided by comparing its `/proc/<pid>/ns/time` with the VM's. The label still sets a start offset. `tug.clock=none` makes tug-runc remove the time namespace, so the container keeps the VM's clock; `tug clock` then refuses it by name, or skips it in a project and says so. A container that joins another's processes (`--pid=container:`, compose `pid: service:`) gets that container's time namespace through `/proc/<pid>/ns/time`, so the two never disagree.

`bench/scripts/tug/clock_any.sh` (new) and the phase 2 list `bench/scripts/tug/clock_tests.sh`, on the final kernel and agent.

`clock_gettime(CLOCK_REALTIME)`, 10 million calls (`clocktest loop`), three runs, ns per call (phase 2 measured 12.1 to 12.6):

| Container | ns per call |
|---|---|
| no label (own namespace, no offset) | 11.90, 11.78, 11.78 |
| `tug.clock=-30d` | 11.92, 12.28, 12.14 |
| `tug.clock=none` (VM's namespace) | 12.17, 11.77, 11.77 |

- `docker run --rm alpine true`, 10 runs, zsh `EPOCHREALTIME`: before 98 to 111 ms, median 102.5; after 93 to 137 ms, median 103 (stack of 6 containers running in both).
- In a default container `CLOCK_MONOTONIC`, `CLOCK_BOOTTIME` and `/proc/uptime` match the VM's (16.30 against 16.34, read 0.04 s apart).
- `--pid=container:tugtest-a` started, shared tugtest-a's time namespace, and moved with it to -30d. `--pid=host` and `--privileged` containers started. `tug clock` on a `tug.clock=none` container answered `tugtest-b shares the VM's clock (label tug.clock=none), so its clock cannot change`.
- Docker-in-Docker (`docker:dind --privileged`): the inner container read the outer one's moved clock, 2026-11-05 after `tug clock tugtest-dind -30d`.
- `clock_tests.sh`: all nine sections ran and exited 0: date in sh, Python, Node, Java and Go at no label, -30d, +365d and a fixed moment; Postgres `now()`; rate of a shifted clock; sleeps and absolute deadlines; `docker exec`, also a session already running while the clock moved; a running loop moved from -30d to +365d; a compose project with two services agreeing within 0.005 ms; `clock_settime` refused; file times and `btime` not shifted.
- The trial stack, with the user's compose file unchanged: `tug clock --project core_dev_setup -30d` moved all 7 containers and `core_pg_db` answered `now()` 2026-11-05; `+60d` gave 2027-02-03; `reset` gave the Mac's time, 2026-12-05.

## 6. Small fixes

- **`tug install` from PATH.** It looked for tugd next to `argv[0]`. Reproduced: `PATH=<folder with a symlink to tug>:$PATH tug install` from another folder printed `no tugd next to tug at <cwd>/tugd`. Fix: resolve `Bundle.main.executableURL` and its symlinks. After: the same command, with tug a symlink in a PATH folder and the current folder elsewhere, installed the agent with `ProgramArguments` `/Users/kratos/hehe/tug/build/tug/bin/tugd`, and Docker answered through it.
- **vmnet interface after stop.** libkrun calls `_exit` as soon as the guest powers off (`src/vmm/src/lib.rs`), and tugd let the guest power off before it stopped the interface, so the stop could be cut short and macOS cleaned up later. tugd now stops the interface while the halted guest waits. `bash bench/scripts/tug/vmnet_after_stop.sh 8`: before 5 to 6 ms in 8 of 8 cycles, so the 3 s case did not reproduce; after 5 to 6 ms in 8 of 8 cycles. The README's "within 1 s" stays.
- **`docker buildx ls` and `/var/run/docker.sock`.** Not created (it needs root). The README now names the two supported ways, `docker context use tug` and `DOCKER_HOST=unix://$HOME/.tug/docker.sock`, and the Testcontainers setting.
- **fsync on a bind mount.** It does reach the Mac before the guest call returns. libkrun's server answers FUSE_FSYNC with `fsync()` on the host file, synchronously on the vCPU thread that took the request (patch 0001), and the guest completes a request only when its answer is in the used ring (the kernel patch `virtio-fs-complete-on-submit` only reaps answers already there). `sample` of tugd during a guest loop of 8 KiB write plus fsync on a bind mount found `fsync` in libsystem_kernel under `PassthroughFs::fsync` on the `fc_vcpu` threads in 569 samples. Rates: the guest loop ran at 24,399 per second (41 us each); the same loop on the Mac on the same folder ran at 57,420 per second with `fsync` (17 us) and 258 per second with `F_FULLFSYNC`. A bind mount is faster than a volume because it costs one host `fsync` of one file, while a volume fsync is an ext4 journal commit plus a flush of data.img. It is the same guarantee as `diskFlush: fsync` (a normal `fsync`, not `F_FULLFSYNC`). No fix needed.

## Regression gate

| Check | Result |
|---|---|
| `swift test` | 22 tests in 4 suites pass |
| `go vet ./...`, `go test ./...` (in `guest/agent/build.sh`) | pass |
| `bench/scripts/tug/fresh.sh` | 66 of 67 on the first run. The failing one, `npm ci then require('express')`, printed `ok`; npm had added a notice that version 12.2.3 is out, and the check compares the whole output. The script now sets `NPM_CONFIG_UPDATE_NOTIFIER=false`; the same command then printed only `ok`. |
| `bench/scripts/tug/bind_bench.sh after 3` | npm ci median 7.32 s (7.24 to 7.58), find 0.216 s, tar 2.07 s (1.94 to 3.36, first run cold). Phase 5: 7.4, 0.21, 1.9 s |
| `docker run --rm alpine true`, 10 runs | median 103 ms |
| cold `docker ps` | 1.01 to 1.16 s, see below |
| trial stack up, `trial/verify.sh` | 81 table counts plus 10 database table counts match `orbstack_truth.txt`, fail=0 |
| `kill -9` of tugd with the stack running | next `docker ps` answered in 1.61 s with 7 containers, Postgres accepted connections, pgAdmin answered, verify.sh fail=0 |
| idle memory and CPU | task 1 table, final build except the read-ahead change |
| guest log | 0 WARNING, `tainted` 0 |

Cold `docker ps`: phase 3 measured 0.47 s with no containers to restore. On this Tug the user's stack is always there, and its services use `restart: always`, which dockerd restarts at every boot even after `docker compose stop`; dockerd answers only after it has restored them. One cold start in the tugd log: VM ready 0.22 s after launch, all 15 Mac ports open 0.31 s later, the last bind mounted container (Postgres) started 0.58 s after that, `docker ps` answered at 1.16 s. Phase 3's comparable case (kill -9 with the stack) was 0.77 s. I could not measure an empty VM without removing or changing the user's containers, so I cannot say how much of the difference is this batch. Every container now opens its ports on both 127.0.0.1 and ::1 and dockerd starts a proxy for 0.0.0.0 and :: each, which is more work per port at boot.

## Trial findings rerun

| Finding | Reproduction | Before | After |
|---|---|---|---|
| data 2: footprint not handed back after load | `stack_load_idle.sh` | 4.16 to 4.26 GB at 10 min | 3.46 to 3.61 GB. Partly fixed: target missed by about 1.7 GB, see task 1 |
| data 3: idle CPU 8 to 21% | `thread_cpu.sh`, `stack_load_idle.sh` | 8.0 to 8.3% mean | 7.3 to 8.3% mean. Explained, not reduced: Tug's own share is under 0.5% |
| data 6: `vm.max_map_count`, overcommit, inotify, nofile | `batch_a_checks.sh` | defaults | pass |
| data 7: data.img does not shrink | `fill_delete_wait.sh` | no change in 150 s | back to the start size in 120 s, pass |
| data 13: kernel WARNING at fuse_ilookup, tainted | `watch_stress.sh 60` | 1085 WARNING, tainted 512 | 0, 0, pass |
| lang F1: spurious IN_CREATE on a Mac append | `watch_stress.sh` first line | CREATE, MODIFY, CLOSE_WRITE | MODIFY, CLOSE_WRITE, pass |
| lang F2: ports only on 127.0.0.1 in the VM, not reachable from containers | `batch_a_checks.sh` ports | refused at 172.17.0.1 | answers, pass |
| lang F3: no `host.docker.internal` | `batch_a_checks.sh` | bad address | resolves to 192.168.205.1, a 0.0.0.0 Mac server answers, pass. A 127.0.0.1-only Mac server does not answer: not fixed |
| lang F4: `tug clock` only on labelled containers | `batch_a_checks.sh`, `clock_any.sh` | refused | moves any container, pass |
| lang F8: swap limit warning | `batch_a_checks.sh` | 1 warning | 0, pass |
| lang F9: IPv6 network | `batch_a_checks.sh` | create fails | works between containers, pass. IPv6 to the internet: not available |
| `tug install` from PATH | symlink in a PATH folder | `no tugd next to tug` | installs, pass |
| vmnet interface outlives tugd 3 s | `vmnet_after_stop.sh 8` | 5 to 6 ms, did not reproduce | 5 to 6 ms |
| fsync on a bind mount | `sample` of tugd during a guest fsync loop | host `fsync` before the guest call returns | no change needed |
