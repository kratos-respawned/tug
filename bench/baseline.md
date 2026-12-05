# Tug phase 0: OrbStack baseline

- Date: 2026-12-04, about 15:05 to 15:30 UTC.
- Machine: Apple M4 Pro, 12 cores, 24 GB, macOS 27.0.1 (26A434), on mains power.
- OrbStack 2.2.5 (2020500), commit bf842321. Docker server 29.8.2. Guest kernel 7.2.12-orbstack-00394-gbecdd6130068 (aarch64, SMP PREEMPT).
- VM limits (`orb config show`, `docker info`): 12 CPUs, `memory_mib: 12288` (guest MemTotal 11.73 GiB), 1 GB swap image, Rosetta on.
- Background load during every test: the user's 10 running containers (core_pg_db, redis, rabbitmq, kafka, pgadmin, redis-commander, 4 mcp-grafana). Nothing was ever pointed at them.

All numbers are median (min to max) over 3 runs unless stated. Raw output is in `results/`.

## How to rerun

Every script takes the runtime from `DOCKER_CONTEXT` (or `DOCKER_HOST`). The host process scripts take `PROC_PATTERN`.

```
cd ~/hehe/tug/bench
PROC_PATTERN=OrbStack ./scripts/01_memory.sh 3
PROC_PATTERN=OrbStack ./scripts/02_idle_cpu.sh 3 60
DOCKER_CONTEXT=orbstack ./scripts/03_latency.sh 10
DOCKER_CONTEXT=orbstack PROJ_SET=small ./scripts/05_bindmount.sh 3
DOCKER_CONTEXT=orbstack PROJ_SET=large ./scripts/05_bindmount.sh 3
DOCKER_CONTEXT=orbstack ./scripts/06_disk.sh 3
DOCKER_CONTEXT=orbstack ./scripts/07_postgres.sh 3
DOCKER_CONTEXT=orbstack ./scripts/08_network.sh 3
DOCKER_CONTEXT=orbstack DATA_IMG=<path to disk image> APP=<app path> ./scripts/09_size_clock.sh 10
DOCKER_CONTEXT=orbstack python3 scripts/10_clock_pipe.py 50
```

For Tug, use `DOCKER_CONTEXT=tug PROC_PATTERN=tugd`. Scripts create only `tugbench-*` containers, volumes and networks and remove them. `05_bindmount.sh` leaves the `tugbench-app` and `tugbench-npmcache` volumes and `bench/tmp/` for reuse. Remove them by hand.

## 1. Memory

Script: `scripts/01_memory.sh`. `vmmap --summary` "Physical footprint" is the task ledger value. It includes the guest RAM the hypervisor has touched and matches Activity Monitor and `top -stats mem`. The `footprint` tool only walks normal regions and misses guest RAM, so it reads far lower.

| Process | Physical footprint (vmmap) | top MEM | RSS | `footprint` tool |
|---|---|---|---|---|
| OrbStack Helper (vmgr, pid 1111) | 2.9 GB (2.9 to 3.0) | 2997 MB (2967 to 3014) | 1.45 GB (1.41 to 1.52) | 152 MB (130 to 173) |
| OrbStack (GUI app, pid 723) | 85.8 MB | 86 MB | 57 MB | 86 MB |

| Guest side | Value |
|---|---|
| Sum of `docker stats` MemUsage, 10 containers | 1636 MiB (kafka 1025, pgadmin 250, postgres 150, rabbitmq 102, others 9 to 38 each) |
| Guest MemTotal / MemFree | 11.73 GiB / 9.04 GiB, so 2.69 GiB used |
| Guest page cache / slab / shmem | 492 MiB / 452 MiB / 164 MiB |

Overhead:
- Host helper (2997 MiB) minus container usage (1636 MiB) is about 1.36 GiB.
- Of that, about 1.1 GiB is inside the guest (page cache, slab, dockerd, containerd, kernel), and about 0.24 GiB is the helper process itself.
- Add the 86 MB GUI app. Total OrbStack cost beyond the containers is about 1.45 GB.

After all benchmarks (`results/01_memory_after_load.txt`), peak footprint had reached 8.6 GB. It came back to 2.9 GB (2.8 to 3.0) within a few minutes, without any action. OrbStack does return guest memory to macOS. Tug's balloon plan has to match this.

## 2. Idle CPU

Script: `scripts/02_idle_cpu.sh`, 3 runs of 60 one-second `top -l` samples (first sample dropped). %CPU is of one core. Idle wakeups come from top's cumulative IDLEW counter, (last minus first) / 60.

| Process | Avg %CPU | Idle wakeups/s | top POWER |
|---|---|---|---|
| OrbStack Helper | 8.29 (8.00 to 8.38) | 19.1 (15.2 to 26.5) | 9.18 (9.09 to 9.23) |
| OrbStack GUI | 0.00 | 0.0 (0.0 to 0.1) | 0.00 |

Guest workload from `docker stats` (one snapshot at the end of each run): kafka 1.4 to 2.0%, postgres 0.8 to 1.4%, rabbitmq 0.3 to 0.6%, redis 0.3 to 0.4%, pgadmin 0.05%, the rest 0%. Sum 3.78% (2.84 to 3.91).

VM overhead at idle is the helper's 8.3% minus the containers' 3.8%, about 4.5% of one core. This is rough, because the container figure is a point sample. Power was measured without sudo, so it is top's unitless POWER score, not watts from powermetrics.

## 3. Container start latency

Script: `scripts/03_latency.sh`. `docker run --rm --name tugbench-x alpine true`, image already pulled, one warm-up run not counted, 10 runs.

| Metric | Median | Range |
|---|---|---|
| `docker run --rm alpine true` | 257 ms | 231 to 289 ms |

## 4. Docker API latency

Same script, 10 runs each. These are wall clock times, including CLI process start.

| Command | Median | Range |
|---|---|---|
| `docker version` | 20.5 ms | 19.3 to 25.6 ms |
| `docker ps` | 32.9 ms | 29.1 to 37.2 ms |

## 5. Bind mount file I/O

Script: `scripts/05_bindmount.sh`. Image node:24 in the container, Node 24.15 (Volta) natively. Command: `npm ci --prefer-offline --no-audit --no-fund`. The npm cache was warmed once before timing, in a named volume for containers and in `~/.npm` natively, so network time is close to zero. node_modules was deleted before each timed run. Times are taken inside the container, so container start is not included.

Two dependency sets:
- small: express, lodash, axios, pg, typescript, eslint 8, typescript-eslint, jest, ts-jest, prettier, webpack, babel. 14,073 files, 149 MB.
- large: small plus next, react, @aws-sdk/client-s3, nestjs, typeorm, MUI, emotion, googleapis, firebase-admin, rxjs, vite, storybook, sass. 44,439 files, 728 MB.

`npm ci`, seconds:

| Set | Bind mount (`-v $PWD:/app`) | Named volume | Native Mac |
|---|---|---|---|
| small | 1.79 (1.78 to 1.80) | 1.53 (1.42 to 1.55) | 1.36 (1.34 to 1.43) |
| large | 6.89 (6.18 to 7.21) | 5.20 (5.08 to 5.21) | 4.62 (4.48 to 4.77) |

On the large set, the bind mount is 1.32 times the volume and 1.49 times native.

Full recursive read, warm cache, seconds:

| Set | Command | Bind mount | Named volume | Native Mac |
|---|---|---|---|---|
| small | `find . -type f \| wc -l` | 0.126 (0.097 to 0.135) | 0.011 (0.009 to 0.011) | 0.119 (0.106 to 0.122) |
| small | `tar cf - node_modules \| wc -c` | 0.470 (0.460 to 0.642) | 0.082 (0.076 to 0.088) | 4.82 (4.73 to 5.19) |
| large | `find . -type f \| wc -l` | 0.281 (0.266 to 0.391) | 0.032 (0.032 to 0.036) | 0.299 (0.298 to 0.304) |
| large | `tar cf - node_modules \| wc -c` | 1.67 (1.57 to 6.92) | 0.314 (0.307 to 0.317) | 15.9 (14.7 to 15.9) |

- The first bind mount tar on the large set took 6.92 s and later runs took about 1.6 s. That first run is the cold path through the share.
- The native tar column is macOS bsdtar, which reads extended attributes and ACLs per file. It is not comparable to GNU tar in the container. Do not read it as "the Mac disk is slow".

## 6. Disk (named volume)

Script: `scripts/06_disk.sh`. Debian stable-slim GNU dd with 1 GiB at bs=1M. fio from Alpine: 4k blocks, 512 MiB file, iodepth 32, libaio, direct, 30 s per test.

| Test | Median | Range |
|---|---|---|
| dd write, `conv=fsync` | 2.2 GB/s | 1.5 to 2.8 |
| dd write, `oflag=direct` | 4.7 GB/s | 3.8 to 5.3 |
| dd read, `iflag=direct` | 13.3 GB/s | 13.2 to 13.5 |
| dd read after guest `drop_caches` | 15.3 GB/s | 7.2 to 17.1 |
| fio 4k random read | 473k IOPS (1.85 GiB/s) | 473k to 476k |
| fio 4k random write | 66.8k IOPS (261 MiB/s) | 64.9k to 68.0k |

These measure the guest to host storage path with the Mac's page cache in play, not the SSD. Read rates above about 7 GB/s are impossible for this SSD.

## 7. Postgres

Script: `scripts/07_postgres.sh`. Throwaway `tugbench-pg` (postgres:16.4) on a named volume, published on 127.0.0.1:55432. pgbench ran inside the container over TCP to 127.0.0.1. Commands: `pgbench -i -s 10`, then `pgbench -c 8 -j 4 -T 30`, 3 times.

| Metric | Median | Range |
|---|---|---|
| TPS (TPC-B like, excluding connection time) | 5388 | 5130 to 5662 |
| Average latency | 1.485 ms | 1.413 to 1.560 ms |
| `pgbench -i -s 10` | 0.48 s | 0.46 to 0.49 s |

The host run was skipped, because pgbench is not installed on the Mac.

## 8. Network

Script: `scripts/08_network.sh`.

| Test | Median | Range |
|---|---|---|
| iperf3, container to container on a user bridge, 1 stream, 10 s | 107 Gbit/s | 107 to 116 |
| iperf3, container to container, 4 streams | 365 Gbit/s | 363 to 368 |
| Mac to container through a published port (Python socket client, 4 GiB into busybox `nc -l`) | 26.2 Gbit/s | 23.5 to 26.2 |
| HTTP to nginx:alpine on 127.0.0.1:58080, `ab -n 1000 -c 1` | 0.278 ms per request (3598 req/s) | 0.261 to 0.292 ms |
| Same, `ab -n 10000 -c 16` | 6813 req/s | 6796 to 17171 |
| 1000 sequential `curl` calls | 7.17 ms per request | 7.01 to 7.19 |

- iperf3 is not installed on the Mac, so iperf3 ran container to container. The Mac to container line uses a Python socket client instead.
- The curl loop is mostly curl process start. 200 curls to a closed port took 5.65 ms each, so the network part is about 1.5 ms. Use the `ab -c 1` number as the latency baseline.

## 9. Size on disk

Script: `scripts/09_size_clock.sh`.

| Item | Size |
|---|---|
| /Applications/OrbStack.app | 702 MB (includes a 430 MB rootfs.img) |
| `~/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img.raw`, allocated | 5.0 GB at start, 7.4 GB at end |
| Same file, logical (sparse) | 494 GB |
| swap.img | 1.07 GB |
| `docker system df` at start and after cleanup | Images 12, 4.645 GB. Containers 13, 27 MB. Local volumes 7, 1.143 GB. Build cache 0. |

- `du` on the group container is blocked by macOS privacy protection (TCC). The path was found with `lsof -p <helper pid>`, and allocated size was read with `stat -f %b` (512-byte blocks).
- Docker's view went back to the starting size after cleanup, about 2.5 GB of images and volumes removed. The image file stayed at 7.4 GB. Space freed inside the guest was not given back to APFS, at least not within minutes.

## 10. Clock

Scripts: `scripts/09_size_clock.sh` and `scripts/10_clock_pipe.py`. Read only.

| Method | Skew (container minus Mac) |
|---|---|
| `date -u` on the Mac vs `docker run --rm alpine date -u` | Same second |
| One long-lived `docker exec -i` pipe, 3 x 50 samples, sample with the lowest round trip | 0.01 to 0.17 ms (round trip 1.65 to 2.35 ms) |
| Same, median over all samples | 0.63 ms (0.62 to 0.65) |
| One `docker exec date` per sample (biased by exec setup) | 16.1 ms (14.6 to 26.1), not real skew |

The container clock tracks the Mac to well under 1 ms.

## Not measured

- Cold start of OrbStack. It needs a restart, which was not allowed.
- Watts. powermetrics needs sudo, so top's POWER column was used.
- pgbench from the Mac, and iperf3 from the Mac. Neither tool is installed, and installing host software was not allowed.

## Caveats

- The user's 10 containers ran the whole time. kafka, postgres and rabbitmq use about 3 to 4% of a core and 1.6 GiB, and they add noise to every number. Their own CPU and memory are subtracted only roughly.
- Idle CPU per container comes from one `docker stats` snapshot per run, not an average.
- Four `docker` client processes from the mcp-grafana sessions were running on the host. They are not counted as OrbStack.
- npm used a warm cache, so these are install-from-cache numbers. A cold install would be dominated by the network.
- Recursive read numbers are warm cache, except the first large bind mount tar.
- dd and fio go through the Mac's page cache. Treat them as the virtual disk path, not SSD speed. fsync from the guest may not reach the SSD.
- Memory numbers depend on how long the VM has been up. Before this run it had been up 27 hours. Peak footprint was 3.6 GB before testing and 8.6 GB after.
- The `ab -c 16` third run (17171 req/s) is an outlier against 6800 in the other two. Treat that line as noisy.
- The data image only grew during testing. Some of its 7.4 GB end size is space freed by this benchmark that was never trimmed back.
