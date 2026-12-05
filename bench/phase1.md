# Tug phase 1: boot spike

- Date: 2026-12-04, about 15:00 to 17:30 UTC. Same Mac as phase 0: M4 Pro, 12 cores, 24 GB, macOS 27.0.1, on mains power.
- OrbStack kept running the user's stack the whole time, so every number below has that background load.
- Raw output is in `results/phase1/`. All numbers are median (min to max) over the stated runs.

## What was built

| Part | Detail |
|---|---|
| Kernel | Linux 6.18.66 (longterm), `6.18.66-tug`, arm64, 4K pages, no modules, HZ=100, NO_HZ_IDLE. Base is Apple's containerization `kernel/config-arm64` (`guest/kernel/base-config`) plus `guest/kernel/tug.fragment`. Built by `guest/kernel/build.sh` in a throwaway Alpine container on OrbStack, about 3.5 minutes cold, 25 s incremental. Moby `check-config.sh`: every "Generally Necessary" item enabled (`results/phase1/check-config.txt`). A 16K page variant (`build.sh 16k`) was built for one balloon experiment. |
| Rootfs | Alpine 3.25 packages: Docker 29.10.1, containerd 2.4.2, runc, iptables, nftables, socat, e2fsprogs. 1 GiB ext4 image, about 160 MB used. Built by `guest/rootfs/build.sh`. busybox init runs `/etc/tug/boot`, then containerd, dockerd and two socat vsock listeners (docker socket on port 2375, power off on 1024). |
| Data disk | Sparse 64 GiB raw image, formatted on first boot, holds `/var/lib/docker` and `/var/lib/containerd`. |
| Back end A | `tugd` (Swift, `Sources/tugd`): VZLinuxBootLoader, two virtio-blk disks, NAT, virtiofs share of /Users, traditional balloon, entropy, virtio console to `~/.tug/console.log`, vsock. Serves `~/.tug/docker.sock` and proxies each connection over vsock with DispatchIO. `~/.tug/control.sock` takes `memory <MiB>` to set the balloon target. Ad-hoc signed with `com.apple.security.virtualization`. |
| Back end B | `tugkrun` (Swift, `Sources/tugkrun`) on Homebrew libkrun 1.19.8, booting the same kernel and rootfs. Network through gvproxy v0.9.1 (built in a container, `guest/network/build-gvproxy.sh`). Free page reporting in libkrun's `REPLACE` mode. Signed with `com.apple.security.hypervisor`. krunkit was not usable because it only boots EFI disk images, so a small launcher was written instead. |

Both back ends ran with 4 vCPUs and 8 GiB. OrbStack had 12 CPUs and 12 GiB.

## Results

| Test | OrbStack baseline | A: Virtualization.framework | B: libkrun |
|---|---|---|---|
| hello-world, alpine, pull | works | works | works |
| `-p 8080:80` reachable | localhost | at VM IP 192.168.64.x, 200 OK | not at VM IP (gvproxy subnet is not routed from the Mac). Works through a gvproxy forward on 127.0.0.1 |
| Cold boot to `docker version` (5 runs) | not measured (restart not allowed) | 0.79 s (0.75 to 1.25) | 0.33 s (0.30 to 0.38) |
| Clean shutdown after SIGINT (5 runs) | not measured | 2.65 s (2.54 to 2.77) | 2.52 s (2.49 to 2.59) |
| Idle host memory, 0 containers, 2 min after boot | 2.9 GB with 10 containers, not comparable | 543 MB (VM process 529 MB + tugd 14 MB) | 685 MB (tugkrun 671 MB + gvproxy 14 MB) |
| Idle %CPU of one core (3 x 60 s) | 8.29 with 10 containers | 0.41 (0.40 to 0.42) | 0.46 (0.44 to 0.49) |
| Idle wakeups/s | 19.1 with 10 containers | 2.0 (1.6 to 2.1) | 3.0 (1.9 to 3.9), plus gvproxy 0.1 |
| Memory peak in the return test | 8.6 GB after the phase 0 load | 4.6 GB | 5.5 GB (5.9 to 6.0 in the repeat runs) |
| Memory back after freeing in the guest | back to 2.9 GB in minutes, no action | No. Stays at peak. See below | Yes, on its own, to 0.75 to 0.81 GB in 17.3 s (17.1 to 19.9), 3 runs |
| `docker run --rm alpine true` (10 runs) | 257 ms (231 to 289) | 302 ms (261 to 366) | 306 ms (232 to 364) |
| `docker version` (10 runs) | 20.5 ms (19.3 to 25.6) | 18.9 ms (17.8 to 24.8) | 18.6 ms (17.8 to 27.2) |
| `docker ps` (10 runs) | 32.9 ms (29.1 to 37.2) | 16.4 ms (16.0 to 16.6) | 16.8 ms (15.9 to 17.3) |
| `npm ci` large, bind mount (3 runs) | 6.89 s (6.18 to 7.21) | 15.45 s (14.80 to 17.56) | 14.37 s (14.35 to 15.04) |
| `npm ci` large, named volume | 5.20 s (5.08 to 5.21) | 6.70 s (6.22 to 6.78) | 6.78 s (6.53 to 6.85) |
| `npm ci` large, native Mac | 4.62 s (4.48 to 4.77) | 4.26 s (4.24 to 4.28) | 4.42 s (4.39 to 4.46) |
| `find` large, bind mount | 0.281 s | 1.09 s (1.05 to 1.12) | 1.65 s (1.61 to 2.19) |
| `find` large, volume | 0.032 s | 0.034 s (0.033 to 0.041) | 0.034 s (0.034 to 0.043) |
| `tar` large, bind mount | 1.67 s (1.57 to 6.92) | 8.14 s (7.98 to 8.30) | 9.24 s (9.24 to 12.55) |
| `tar` large, volume | 0.314 s | 0.306 s (0.293 to 0.346) | 0.312 s (0.297 to 0.360) |
| pgbench TPS (3 runs) | 5388 (5130 to 5662) | 17307 (17043 to 17691) | 17550 (17057 to 17664) |
| pgbench latency | 1.485 ms | 0.462 ms (0.452 to 0.469) | 0.456 ms (0.453 to 0.469) |
| Discard / trim | image never shrank | works: virtio-blk advertises discard, fstrim gives space back | works, same |
| Data image after pull, rmi, fstrim (3 runs) | 7.4 GB, never shrank | pull +1.7 to 2.3 GB, rmi alone 0, fstrim back to 3.90 to 3.92 GB | pull +1.5 to 2.2 GB, rmi alone 0, fstrim back to 3.89 to 3.92 GB |

## Memory return in detail

Method (`scripts/tug/memory_return.sh`): touch 4 GiB in a tmpfs inside a container and exit, write and read a 2 GiB file and delete it, then try each step and read the host footprint with `vmmap --summary` after each. A sampler logged the footprint every 2 s.

Back end A, first run (`A_memory_return.txt`):

| Step | VM process footprint |
|---|---|
| Start | 594 MB |
| After 4 GiB touched and freed | 4.6 GB |
| After 2 GiB page cache file | 4.6 GB (the guest reused the freed pages) |
| 60 s, no action | 4.6 GB |
| drop_caches | 4.6 GB |
| compact_memory | 4.6 GB |
| Balloon target 1024 MiB, 30 s | 2.7 GB |
| Balloon back to 8192 MiB | 2.7 GB |
| 1, 3, 5 min later | 2.7, 2.6, 2.6 GB |
| Touch 4 GiB again | 4.6 GB, guest sees all 8 GiB, so reuse works |

Back end A, later attempts on the same running VM, each after the guest had freed the memory:
- Balloon 512 MiB held 120 s: 4.6 GB the whole time (`A_memory_balloon512.txt`). The guest did inflate (free 62 MiB inside).
- Balloon 512, then 1024, then 2048 MiB, 20 s each: 4.6, 4.6, 4.7 GB.
- drop_caches and compaction first, then balloon 1024 MiB: 4.7 GB.
- 16K page guest kernel, fresh VM, full script (`A16k_memory_return.txt`): 4.5 GB before the balloon, 4.5 GB after it, 4.5 GB 5 minutes later.
- With the balloon inflated, a 6 GiB allocation on the Mac pushed 1.1 GB of the VM's memory into the macOS compressor instead of freeing it (`A16k_memory_pressure.txt`).

Back end B (`B_memory_return.txt`, `B_memory_return_runs.txt`): free page reporting returned the memory with no action. 5.5 GB peak, 745 MB at the 60 s mark, and the 2 s samples show it was already under 1.2 GB about 10 s after the load ended. Three repeat runs: back under 1 GB after 17.1, 19.9 and 17.3 s. drop_caches and compaction changed nothing more because there was nothing left. After the return, touching 4 GiB again worked and the footprint went back to 4.7 GB.

## Answers

1. Fast boot and cheap idle. A: yes. 0.79 s to a working `docker version`, 543 MB, 0.41% of a core and 2 wakeups/s idle. B: yes. 0.33 s, 685 MB, 0.46% of a core and 3 wakeups/s.
2. Memory comes back to macOS. A: no, not reliably. drop_caches and compaction do nothing on the host. The traditional balloon returned 1.9 of 4.0 GB once, on the first try in a fresh VM, and returned nothing in five later tries, including one on a 16K page kernel. The pages stay counted and get compressed under pressure. The Virtualization.framework balloon device offers no free page reporting (feature bit 5 is off). B: yes. All of it, by itself, in about 17 s, through free page reporting in libkrun's `REPLACE` mode. This matches or beats OrbStack's "minutes".
3. Bind mounts. A: 15.45 s for `npm ci` on a bind mount, 2.2 times OrbStack's 6.89 s and 2.3 times A's own volume. Metadata is 4 to 5 times slower than OrbStack. B: 14.37 s, about the same as A, with slower metadata (`find` 1.65 s). Neither plain virtiofs comes near OrbStack.

## Recommendation

B, libkrun on Hypervisor.framework. Memory return is the hard requirement and only B meets it. B also boots in half the time, and everything else measured the same within noise. The cost is that Tug then owns more: a userspace network (gvproxy here, so published ports need a forwarder, and network speed is untested), no supported Rosetta path, and a Homebrew C library. Bind mount speed is a problem for both back ends and needs its own work in either case. Before committing to B, measure network throughput through gvproxy and try libkrun's virtiofs options (DAX window, cache policy) on the npm benchmark.

## Exact commands

```
guest/build.sh                                   # kernel and rootfs from scratch
guest/kernel/build.sh 16k                        # 16K page variant, balloon experiment only
guest/network/build-gvproxy.sh                   # gvproxy for back end B
./build.sh                                       # tugd and tugkrun, signed
cd bench
scripts/tug/boot.sh 5                            # A; BACKEND=krun for B, same for the next lines
scripts/tug/idle.sh
scripts/tug/memory_return.sh                     # with the VM running
scripts/03_latency.sh 10                         # DOCKER_HOST=unix://$HOME/.tug/docker.sock
PROJ_SET=large scripts/05_bindmount.sh 3
scripts/07_postgres.sh 3
scripts/tug/disk_return.sh                       # B: scripts/tug/disk_return.sh ~/.tug/krun-data.img
```

`scripts/tug/start.sh` / `stop.sh` (A) and `start-krun.sh` / `stop-krun.sh` (B) start and stop a VM by hand. The phase 0 scripts needed no change: `DOCKER_HOST` was enough.

## Things found and fixed along the way

- Virtualization.framework disks default to F_FULLFSYNC on every guest flush. That cost about 9 ms per fsync and made `alpine true` take 650 ms. A now uses plain fsync (`synchronizationMode: .fsync`), B uses libkrun's `KRUN_SYNC_RELAXED`. This also explains most of the pgbench gap: OrbStack is likely flushing harder. Power loss can lose recent guest writes in both.
- `rcupdate.rcu_expedited=1` on the kernel command line cut container start from about 400 ms to 300 ms and boot from 1.2 s to 0.7 s. Network namespace setup was the slow part.
- Docker 29 uses the containerd image store, so `/var/lib/containerd` must be on the data disk too.
- socat's default 0.5 s half close timeout cut off `docker run` output for any container running longer than half a second. The guest socat now runs with `-t 86400`.
- libkrun's vsock to Unix socket bridge drops a connection when the client half closes, which also lost `docker run` output. tugkrun therefore puts its own relay in front and does not pass the half close on.
- SIGPIPE killed tugd when a client hung up mid reply. Both launchers ignore it now.

## Caveats

- 4 vCPUs and 8 GiB against OrbStack's 12 and 12. The volume `npm ci` (6.7 s against 5.2 s) is probably the CPU difference. Container start may be too.
- OrbStack had 10 containers running during phase 0. Tug ran with none, while those 10 kept running on OrbStack beside it. Idle figures are not comparable with OrbStack's.
- pgbench TPS depends on how hard each runtime flushes to disk. Do not read 17k against 5.4k as "Tug is 3 times faster".
- The "find" and "tar" native columns vary a lot between runs on the Mac (tar 2.1 s in A's run, 17 s in B's). Use the container columns.
- Boot times include starting the launcher and the polling `docker version` client. A's first boot after a rebuild was slower (1.25 s).
- The A balloon result is from a handful of tries. The one partial release on the first try was not reproduced, and its cause is unknown.
- Each A boot gets a new random MAC, so the VM IP changes (192.168.64.2 to .18 seen) and leases pile up in `/var/db/dhcpd_leases`.
- Shutdown takes about 2.6 s in both, mostly busybox init's wait between SIGTERM and SIGKILL.
- The relay buffers without a limit. Large uploads such as `docker load` could use a lot of host memory. Not tested.
- Network throughput (iperf, `ab`) was not measured for either back end.
- Rosetta and Mac clock following were not in scope.
