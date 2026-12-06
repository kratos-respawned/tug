# Tug against OrbStack, final build (2026-12-06 and 07)

- Machine: M4 Pro, 12 cores, 24 GB, macOS 27.0.1, on mains power. Tug: `integration/stable` head 5328c30, installed (launchd agent `dev.tug.daemon`), 4 CPUs and 7.82 GiB guest memory unless a row says 12/12. OrbStack 2.2.5, 12 CPUs, 12 GiB. Kernel 6.18.66-tug, FEX 2612.
- Raw outputs, one file per measurement: `bench/results/final/`. Scripts are the repo's own (`03_latency.sh`, `01_memory.sh`, `06_disk.sh`, `07_postgres.sh`, `bind_bench.sh`, `npm_threads.sh`, `net_bench.sh`, `net_latency.sh`, `mem/load_idle.sh`, `mem/alloc_twice.sh`, `mem/rewarm.sh`, `cold_start_split.sh`, `x86/quick.sh`, `fresh.sh`). The few small wrappers and scratch copies that I needed (installed Tug instead of a second tugd, `tugbench-*` names, alternating the engines) are in `bench/tmp/final/scripts/`. Nothing in the repo was changed.
- **Every timing here is provisional.** The machine was never quiet in the sense of the brief (1 minute load below 3 for a whole measurement). Load at the start of each file is in the raw files, with the top CPU users. Usual users: `mds_stores` and `mdworker_shared` (Spotlight, busy after the reboot), WindowServer (the user's screen), `Burrow`, `mediaanalysisd`, `ghostty`, and from about 21:00 the user working on the Mac. Load average at start of the timed rows was 2.0 to 7.6, mostly 3 to 5. Memory free stayed at 79 to 90 percent and swap at 0 for the whole job (the 10 percent rule never fired).
- Waiting for quiet was cut from 15 minutes to 2 minutes and then to 30 seconds to save time, so most rows are marked "not quiet".
- Median and range are over the n shown. n is 3 to 5 for runs under a minute and 2 to 3 for the 25 minute runs, less where noted.
- Verdict wording: "ahead" and "behind" are about Tug, in percent of the time or of the amount (lower is better for times, sizes and CPU, higher is better for rates). Under 5 percent I call it level.

## 1. Container start

Pooled over five rounds of 20 runs each, rounds alternating engines (4 rounds before the Mac was rebooted at 19:18, the last one after). Load at start 2.2 to 3.0 before the reboot, about 3 to 5 after.

| Row | Tug | OrbStack | Verdict |
|---|---|---|---|
| `docker run --rm alpine true`, median of 5 round medians | 0.117 s (0.109 to 0.140) | 0.242 s (0.223 to 0.250) | Tug ahead 52% |
| same, all 100 single runs | 0.118 s (0.101 to 0.211) | 0.239 s (0.196 to 0.312) | Tug ahead 51% |
| `docker version` | 21.1 ms (20.5 to 21.7) | 18.9 ms (18.5 to 19.7) | Tug behind 12% |
| `docker ps` | 29.0 ms (28.2 to 30.1) | 16.3 ms (16.1 to 18.5) | Tug behind 78% |

Cold start, Tug only (OrbStack was left running, which is its normal state, so there is no cold figure for it). `tug stop`, 3 s, then the command. Load 2.4 to 3.0, not quiet.

| Row | Tug | Note |
|---|---|---|
| cold `docker ps`, no containers come back, n=5 | 0.957 s (0.903 to 0.995) | |
| cold `docker run --rm alpine true`, n=5 | 1.077 s (1.011 to 1.153) | |
| first `docker ps` after the VM stopped by itself (75 s idle), n=3 | 1.035 s (0.980 to 1.131) | `tug status` said "VM stopped" all 3 times |
| cold `docker ps` with the 6 `restart: always` trial containers coming back, n=10 | 1.18 s (1.11 to 1.54) | the earlier docs' 1.2 to 1.5 s case |
| cold `docker run` with them, n=10 | 1.30 s (1.16 to 1.44) | |
| split of a cold `docker ps` (n=3) | VM ready 0.33 to 0.38 s, dockerd starts at 0.51 to 0.57 s, buildkit start 0.34 to 0.42 s, container restore 0.02 s, API answers at 0.91 to 1.07 s | on the user's engine (39 images, build cache) |

The VM stops by itself after 60 s with no client (3 of 3). Cold start is about 0.96 s here against 0.24 s for a warm OrbStack run, so a first command after idle costs a second.

## 2. Memory

Footprint is `proc_pid_rusage` phys_footprint of the VM process (Tug: `tugd`; OrbStack: `OrbStack Helper`, the vmgr process), as in `bench/memory-return.md`; `vmmap` "Physical footprint" gave the same numbers. OrbStack's GUI process adds 86 MB and is counted in the idle row.

### 2.1 Idle, no containers

Tug: fresh `tug stop` then start, 120 s wait, `idleStopSeconds` 3600 set for the run (deleted afterwards). OrbStack could not be restarted, so it is the state after about 2.5 hours since the reboot with its previous test containers removed. Load 2.0 to 5.6, not quiet, n=3.

| Row | Tug | OrbStack | Verdict |
|---|---|---|---|
| footprint, 4 CPU / 8 GiB (Tug), 12 / 12 (OrbStack) | 460 MB (459 to 461) | 1243 MB (1214 to 1250) (helper 1157, GUI 86) | Tug ahead 63% |
| footprint, Tug at 12 CPU / 12 GiB | 581 MB (n=1) | 1243 MB | Tug ahead 53% |
| guest used (`MemTotal - MemAvailable`) | 271 MB | 573 MB | |

### 2.2 Trial stack loaded, then idle (`load_idle.sh`, 25 minutes)

A throwaway copy of the stack as compose project `tugbench-memstack` on each engine (Postgres, pgAdmin, Redis, Redis Commander, RabbitMQ, Kafka, Redpanda console), its own `cp -Rc` clone of `/Users/kratos/hehe/tug/trial/pgdata` made fresh for every run. Load: pg_dumpall, `pgbench -i -s 20` and 60 s at 8 clients, Kafka 10,000 messages, `docker build --no-cache`. Table: footprint / guest used in MB, and footprint minus guest used. Tug n=3, OrbStack n=2 (the third OrbStack round was dropped on orders). Medians; with n=2 the median is the mean. Load average at start 1.6 to 6.5.

| Idle after load | Tug 4 CPU / 8 GiB | OrbStack 12 / 12 | Verdict on footprint |
|---|---|---|---|
| 2 min | 3398 / 1379 (3395 to 3406), gap 2016 | 2412 / 1602 (2234 and 2590), gap 811 | Tug behind 41% |
| 5 min | 1699 / 1344 (1695 to 1912), gap 355 | 2432 / 1604 (2198 and 2666), gap 828 | Tug ahead 30% |
| 10 min | 1711 / 1344 (1704 to 1730), gap 367 | 2364 / 1600 (2137 and 2590), gap 764 | Tug ahead 28% |
| 25 min | 1713 / 1349 (1712 to 1714), gap 364 | 2375 / 1606 (2189 and 2560), gap 769 | Tug ahead 28% |

Individual rounds, Tug: 2 min 3406, 3395, 3398; 5 min 1912, 1695, 1699; 10 min 1730, 1704, 1711; 25 min 1714, 1712, 1713. OrbStack round 1 / round 2: 2 min 2234 / 2590; 5 min 2198 / 2666; 10 min 2137 / 2590; 25 min 2189 / 2560.

Tug at 12 CPU / 12 GiB, one round only, 10 minutes idle (not 25, on orders): 2 min 3294 / 1442, 5 min 2030 / 1413 (gap 617), 10 min 1853 / 1420 (gap 433). Against the OrbStack rows above: 10 min Tug ahead 22%. It rose from 3294 at 2 min to 2030 at 5 min, the same late first drop as at 4 CPU.

On the same runs:

| Row | Tug | OrbStack | Verdict |
|---|---|---|---|
| pgbench tps in the load step (8 clients) | 15,317, 15,097, 14,990 (4 CPU); 10,504 (12 CPU, n=1) | 12,410, 13,006 (12 CPU) | Tug ahead 19% at 4 CPU; behind 17% at 12 CPU (n=1, not trusted) |
| next burst after 25 idle minutes, `pg_dumpall` first / second, s | 4.4 / 2.1, 3.4 / 2.1, 4.4 / 2.1 (rounds 1 to 3) | 2.8 / 1.7, 1.9 / 1.6 (rounds 1, 2) | first dump: Tug behind 87%; second: behind 27% |
| `npm ci` on a bind mount after the idle, first / second, s | 11.4 / 10.1, 10.4 / 11.0, 10.0 / 10.1 | 10.2 / 10.0, 10.0 / 9.9 | level (3%) |

(The two rows of the next burst are from `rewarm.sh`, run at the end of each load run; the files `11_load_idle_*` hold them. The first dump after idle is slower on both engines because cold cache was dropped.)

### 2.3 Idle CPU with the stack up

Dedicated 10 minute `02_idle_cpu.sh` was not run: the `cpu_s` counter in every load_idle sample gives the CPU of the VM process directly, so idle CPU is its change from minute 10 to minute 20 divided by the time. I started the dedicated test once and killed that one script by PID, as agreed. Tug's own share (separate from the vCPU threads) is not split out: the process is one, and `tugd`'s threads were not sampled.

| Row | Tug | OrbStack | Verdict |
|---|---|---|---|
| VM process CPU, minutes 10 to 20, % of one core | 7.4 (6.8 to 7.6), n=3 | 9.45 (9.2 and 9.7), n=2 | Tug ahead 22% |
| Tug at 12 CPU / 12 GiB, minutes 5 to 10 | 9.8, n=1 | | Tug behind 4% against OrbStack, level; 32% more than Tug at 4 CPU |

The stack's own containers use about 4 to 5 percent of this.

### 2.4 Memory given back after a 4 GiB allocation

A container writes 4 GiB to a tmpfs, deletes it after 30 s, waits 60 s and does it twice (`alloc_twice.sh` with 4 GiB). Footprint in MB sampled every 2 s. 3 runs, first fill and second fill each. Load 2 to 5.

| | Tug | OrbStack |
|---|---|---|
| before | 434 to 486 | 1189 to 1209 |
| peak | 4540 to 4612 | 5130 to 5321 |
| 5 s after the delete | 2977 to 3615 | 5096 to 5148 (not yet), once 1001 |
| 15 s after | 504 to 1058 | 978 to 1006 |
| 30 s after | 462 to 515 | 975 to 1005 |
| 60 s after | 445 to 489 | 976 to 997 |

Tug is back within 30 to 80 MB of where it began 30 s after the delete in all 6 fills, usually by 15 s. OrbStack drops after 5 to 15 s (once under 5 s) to about 200 MB below its start. Level on speed (Tug slower at 5 s, both done by 15 to 30 s), Tug ahead on what is left (about 0.5 GB against 1.0 GB). Mac free pages after the second delete were 3.5 to 5.7 GB for Tug (in the file as `mac_free`). Tug at 12 / 12 was not run for this.

## 3. Bind mounts (large set: 44,445 files, 612 MB)

`bind_bench.sh`, 3 rounds per engine alternating, 3 `npm ci` per round, npm cache in a volume, node:24. Native: `npm ci` on the Mac with `~/.npm`, n=8 after dropping the first run (95.9 s, the first one after the reboot with a cold cache, which looks like a cold cache and not a real value). Load 2.7 to 6.1, not quiet.

| Row | Tug | OrbStack | Native | Verdict (Tug against OrbStack) |
|---|---|---|---|---|
| `npm ci` | 6.74 s (6.34 to 7.02), n=9 | 6.13 s (5.73 to 6.47), n=9 | 4.13 s (4.03 to 4.38), n=8 | Tug behind 10%; 63% over native |
| `find . -type f \| wc -l` | 0.197 s (0.190 to 0.996), n=9 | 0.255 s (0.245 to 0.346), n=9 | | Tug ahead 23% |
| first `tar` after npm ci | 3.65 s (2.92 to 4.04), n=3 | 1.79 s (1.76 to 2.06), n=3 | | Tug behind 104% |
| warm `tar` | 1.79 s (1.74 to 1.85), n=6 | 1.36 s (1.33 to 1.41), n=6 | | Tug behind 31% |

Thread scaling (`npm_threads.sh bind`, `npm ci` wall time; the 8 and 12 CPU rows are single runs and not quiet, load 2.6 and 4.7):

| vCPUs | Tug | OrbStack (12) |
|---|---|---|
| 4 | 6.66 s (6.56 to 6.83), n=3 | 6.36 s (6.26 to 6.46), n=3 |
| 8 | 6.93 s, n=1 | |
| 12 | 7.08 s, n=1 | |

More vCPUs do not help and cost 4 to 6 percent. The cause shows in the thread counters: at 4 vCPUs the npm threads wait 3.9 s in total for a CPU (the first Tug run printed an incomplete snapshot, 3.8 s of CPU), at 12 they wait 0.02 s, and the wall time is still the same. The wait is in the frozen vCPU of each file request, as `perf-bind-net.md` A3 said, and in APFS creating files one at a time.

`bind_bench.sh` at 12 / 12 was not run (time).

## 4. Disk on a named volume

`06_disk.sh` (dd with GNU dd, 1 GiB; fio 4k, 30 s, iodepth 32, libaio, direct) and `07_postgres.sh` (postgres:16.4, `pgbench -i -s 10`, `-c 8 -j 4 -T 30`). n=3 each, rounds alternating. Load 3.5 to 4.8, not quiet. The Mac's page cache is in the path for both engines, so these are not SSD speeds.

| Row | Tug | OrbStack | Verdict |
|---|---|---|---|
| dd write, `conv=fsync` | 2.5 GB/s (1.7 to 2.6) | 3.0 GB/s (2.3 to 3.1) | Tug behind 17% |
| dd write, `oflag=direct` | 2.8 GB/s (2.0 to 8.4) | 9.7 GB/s (7.3 to 10.0) | Tug behind 71% |
| dd read, `iflag=direct` | 10.7 GB/s (9.6 to 10.9) | 14.5 GB/s (14.4 to 14.7) | Tug behind 26% |
| dd read after `drop_caches` | 10.2 GB/s (9.3 to 11.3) | 17.4 GB/s (6.9 to 17.6) | Tug behind 41% (OrbStack range is wide) |
| fio 4k random read | 607k IOPS (543k to 618k) | 500k IOPS (497k to 510k) | Tug ahead 21% |
| fio 4k random write | 237k IOPS (230k to 263k) | 90k IOPS (87k to 91k) | Tug ahead 162% |
| pgbench tps | 18,794 (18,696 to 18,821) | 5,463 (4,340 to 5,524) | Tug ahead 244% |
| pgbench average latency | 0.426 ms (0.425 to 0.428) | 1.464 ms (1.448 to 1.843) | Tug ahead 71% |
| `pgbench -i -s 10` | 0.42 s (0.41 to 0.42) | 0.47 s (0.46 to 0.50) | Tug ahead 11% |

Tug's `diskFlush` is `fsync` (the default), so an fsync in the container is an fsync of the image file on the Mac; that is not the Mac's full-flush. I did not check what OrbStack does for an fsync, so the pgbench gap is a speed result and not a proof of equal durability.

## 5. Network

`net_bench.sh 1 4` (1 run each call, 3 calls per engine alternating, 4 GiB per run) and `net_latency.sh 1` (3 calls per engine), as `perf-bind-net.md`. Load 3.0 to 5.6, not quiet.

| Row, Gbit/s | Tug | OrbStack | Verdict |
|---|---|---|---|
| Mac to container, 1 stream, into busybox `nc` (baseline method) | 23.8 (22.5 to 33.6) | 28.1 (27.1 to 39.5) | Tug behind 15% |
| Mac to container, 1 stream, Python sink | 31.0 (29.4 to 37.5) | 43.3 (42.2 to 46.5) | Tug behind 28% |
| container to Mac, 1 stream | 32.3 (32.2 to 32.3) | 46.4 (45.7 to 46.7) | Tug behind 30% |
| Mac to container, 4 streams | 27.8 (27.5 to 28.9) | 25.9 (25.8 to 26.3) | Tug ahead 7% |
| container to Mac, 4 streams | 20.5 (19.4 to 21.3) | 29.9 (29.0 to 30.0) | Tug behind 31% |
| Tug direct to the VM address, Mac to container / container to Mac, 1 stream | 41.4 (40.4 to 47.5) / 43.1 (42.8 to 44.3) | not applicable | for reference |
| container to container, 1 stream (iperf3, 10 s) | 137 (135 to 137) | 109 (108 to 110) | Tug ahead 26% |
| container to container, 4 streams | 376 (376 to 385) | 366 (366 to 366) | level (3%) |

| Row | Tug | OrbStack | Verdict |
|---|---|---|---|
| `ab -c 1`, ms per request, 1000 requests | 0.371 (0.344 to 0.379) | 0.257 (0.249 to 0.269) | Tug behind 44% |
| `ab -c 16`, requests per second, 20,000 requests | 9,648 (9,604 to 9,730) | 14,183 (9,628 to 16,750) | Tug behind 32% (OrbStack's range is wide; its lowest run equals Tug) |
| failed requests, all runs | 0 | 0 | |

## 6. x86 (amd64 on Tug under FEX, on OrbStack under Rosetta; arm64 for reference)

`x86speed.sh` (the three speed lines of `x86/bench.sh`), 3 runs each, alternating; load 2.6 to 3.0, quiet enough.

| Row, seconds | Tug amd64 | OrbStack amd64 | Verdict | Tug arm64 | OrbStack arm64 |
|---|---|---|---|---|---|
| sha256 of 300 MB | 1.39 (1.39 to 1.41) | 1.21 (1.21 to 1.21) | Tug behind 15% | 0.85 (0.84 to 0.86) | 0.85 (0.85 to 0.93) |
| shell loop, 1M | 1.37 (1.37 to 1.37) | 1.28 (1.23 to 1.28) | Tug behind 7% | 0.90 (0.90 to 0.90) | 0.89 (0.89 to 0.91) |
| node CPU benchmark | 2.42 (2.41 to 2.43) | 2.26 (2.24 to 2.26) | Tug behind 7% | 1.20 (1.19 to 1.20) | 1.20 (1.19 to 1.20) |

arm64 is level. amd64 under FEX is 1.5 to 2.0 times arm64; Rosetta is 1.4 to 1.9 times.

x86 quick runs on Tug (the Java 21, .NET 8 and Go 1.23 test servers built from `trial/stacks/lang` as `tugbench-java-amd64`, `-dotnet-amd64`, `-go-amd64`, with a Postgres, 1 round, load 2.9): all three pass, `crud.py` 3 of 3 and `/stress` 200, container still running at the end (12 s, 10 s and 3 s). One run each, as asked.

## 7. Clock (Tug only)

On the trial stack (`dc.sh up -d`, `verify.sh` 81 table counts and 10 database counts, fail=0 before and after):

- `tug clock --project core_dev_setup -30d` moved all 7 project containers. Postgres `now()` went from 2026-12-06 19:09:01 to 2026-11-06 19:09:03, and `date` in the Redis and RabbitMQ containers to 2026-11-06T19:09:03. A container outside the project (`tugbench-outside`) read 2026-12-06T19:09:03, the Mac's time, and `tug status` showed it as "follows the Mac".
- Postgres kept working (a count over `pg_class` answered 1947).
- `tug clock --project core_dev_setup reset`: all back on the Mac's clock (+0s), Postgres, Redis, RabbitMQ and the outside container all showed 2026-12-06T19:09:07 within the same second as the Mac. Pass.

## 8. Correctness (Tug)

| Check | Before everything | After everything |
|---|---|---|
| `fresh.sh` | 68 passes, 0 failures | 68 passes, 0 failures |
| kernel log lines matching warning, bug: or oops | 0 | 0 |
| kernel taint | 0 | 0 |

The "before" run was taken after the reboot at 19:18, after the first cold start tests, not before every test. The earlier `fresh.sh` run that the reboot cut off was redone.

## 9. Failures and oddities, with evidence

1. **The Mac was force rebooted at about 19:18.** The user found the screen unresponsive. My processes were running until then. Free memory was 86 to 90 percent and swap 0 whenever I read it before the reboot, and 79 to 90 percent with swap 0 for the rest of the job (`bench/results/final/*.mon` and the memfree field in every file header). The scratch folder under `/private/tmp` was lost; the two latency files survived and are used. I rebuilt the scripts in `bench/tmp/final/scripts/`. `fresh.sh` had been running; it was run again.
2. **The six `restart: always` trial containers start with every VM start**, even when stopped by hand, because dockerd restarts them when it starts. My first cold start numbers had them in. I set their restart policy to `no` for the measurements (the list is in `bench/tmp/final/trial_restart_policies.txt`), repeated the cold starts, kept the first set as `02_*_stack_restarts.txt`, and put the original policies back at the end. A `docker ps` on Tug at the start of the job also started the VM and the stack.
3. **OrbStack's six work containers came up by themselves** after the reboot and OrbStack start (restart: always). I stopped them with `docker --context orbstack stop` before measuring. They were never removed or touched otherwise, and are stopped now.
4. **First `npm ci` on the Mac after the reboot took 95.9 s** (the rest 4.03 to 4.38 s). Cold cache. Left out of the median and kept in `03_bind_native.txt`.
5. **`fresh.sh` leaves a node process on the Mac (`watch.js`) holding the output pipe.** It hung my pipeline once. I killed that process by PID. Not a Tug fault.
6. **The load average was above 3 for most of the job.** Cause: Spotlight indexing after the reboot, WindowServer, `Burrow`, `mediaanalysisd`, `ghostty`, and later other work on the Mac. I did not kill anything. See the top lines in the raw files.
7. **Tug's footprint at 2 minutes after the load is 3.4 GB**, 2.0 GB above guest used, in all three runs. The drop to 1.7 to 1.9 GB came before minute 5. `bench/memory-return.md` says the first quiet minute came 2.3 minutes after the load and gave 2.02 GB at that point. Tug is behind OrbStack on this row (2.2 to 2.6 GB).
8. **pgbench at 12 vCPU in the loaded stack, 10,504 tps (n=1), against 15,000 at 4 vCPU.** Not trusted (one run, noisy), needs a rerun.
9. **OrbStack's pgbench volume result is 5.4k tps, Tug's is 18.8k.** The baseline had OrbStack at 5.4k, so that matches. Tug's earlier documents have 13.7k to 15.3k, so Tug is 28 percent above them here.
10. **Nothing crashed or failed in Tug.** No `tugd` crash, no kernel log warning, taint 0, `fresh.sh` 68 of 68 twice. I did not search `~/.tug/tugd.log` or `~/.tug/console.log` for errors line by line.

## 10. Where the numbers differ from the earlier documents

| Item | Earlier | Now |
|---|---|---|
| Tug container start | 0.102 to 0.121 s (`memory-return.md`) | 0.117 s, level |
| OrbStack container start | 0.257 s (`baseline.md`) | 0.242 s, 6 percent lower |
| Tug idle footprint, no containers | 505 MB (`memory-return.md` costs) | 460 MB, 9 percent lower |
| Tug loaded stack, gap at 10 minutes | 0.30 to 0.40 GB | 0.36 GB, same |
| Tug loaded stack, footprint at 2 min | 2.02 GB at 2.3 min | 3.4 GB at 2 min, later drop |
| OrbStack loaded stack gap | 0.54 to 0.65 GB | 0.55 and 0.94 GB (second round higher) |
| Tug idle CPU, stack up | 5.1 percent (`memory-return.md`) | 7.4 percent, 45 percent higher (the Mac was busier) |
| OrbStack idle CPU | 8.3 percent (`baseline.md`) | 9.45 percent, 14 percent higher |
| Tug `npm ci`, bind mount, 4 vCPU | 6.65 to 7.55 s (`perf-bind-net.md`) | 6.74 s, same |
| OrbStack `npm ci` | 6.15 to 6.9 s | 6.13 s, same |
| native `npm ci` | 4.30 s | 4.13 s |
| Tug 1 stream Mac to container | 26 to 36 (Python), 21 to 24 (nc) | 31.0 and 23.8, same |
| OrbStack 1 stream | 43 and 28 to 29 | 43.3 and 28.1, same |
| `ab -c 1` Tug / OrbStack | 0.26 to 0.31 / 0.21 to 0.22 ms | 0.371 / 0.257 ms, 20 to 40 percent higher on both (loaded machine) |
| `ab -c 16` Tug / OrbStack | 9,500 to 10,000 / 11,700 to 16,100 | 9,648 / 14,183, same |
| Tug amd64 sha256, shell loop, node | 1.47 to 1.49, 1.39 to 1.40, 2.49 to 2.53 | 1.39, 1.37, 2.42, 2 to 5 percent faster |
| Tug pgbench on a volume | 13.7k to 15.3k | 18.8k |
| Tug cold `docker ps`, user's engine | 1.23 to 1.50 s | 1.18 s with the stack restarting, 0.96 s without |

## 11. Not measured

- The 3 hour idle run (step 10), by order. It is left to be run separately.
- OrbStack cold start, which needs a restart.
- A third OrbStack loaded-stack round (two done, on orders).
- The Tug 12 CPU / 12 GiB loaded stack for 25 minutes and for more than one round (10 minutes, one round, on orders). The 12 / 12 4 GiB give-back, `bind_bench.sh` at 12 / 12, and disk, network and x86 at 12 / 12 were not run.
- `mem/bind_cache.sh` (needs a libkrun with `fs-stats.patch` and a hand-started VM) and `mem/start_latency.sh` (starts its own `tugd`): replaced by `03_latency.sh` on the installed Tug.
- The dedicated `02_idle_cpu.sh` 10 minute run, and Tug's own share of the CPU apart from the VM threads.
- 8 and 12 vCPU `npm ci` more than once each.

## 12. Rows that need a clean rerun

The user was at the Mac during the run, Spotlight was working and the load was 3 to 7, so every timing is provisional. The most affected:

1. `npm ci`, `find`, `tar` (section 3) and the 8 and 12 vCPU runs (n=1 each).
2. Disk and pgbench (section 4), network throughput and latency (section 5), `ab -c 1` especially.
3. Tug 12 / 12 loaded stack, 25 minutes, 3 rounds, with the third OrbStack round (n=2 now).
4. Container start, pooled medians (load was 3 to 5 in four of the five rounds after the first).
5. Idle CPU (the Mac was busier than in the earlier documents).

Memory footprints (2.1, 2.2 minute 5 and later, 2.4) hardly depend on load and can stand as they are, with OrbStack's idle footprint taken on a VM that had not been freshly started.

## 13. Cleanup

- Every `tugbench-*` object I created is removed on both engines: the stack projects (`down -v`), the `tugbench-load-build` image, the three amd64 test images, the lang network and Postgres, `tugbench-outside`, the disk, pg, sink, source, nginx and iperf objects, and the OrbStack `tugbench-npmcache` volume that `bind_bench.sh` made. My two Postgres clones (`bench/tmp/final/tug/pgdata` and `.../orb/pgdata`) are deleted. The compose files, the scripts and the results stay under `bench/tmp/final/`.
- Left on Tug because earlier work made them, not me: the volumes `tugbench-npmcache`, `tugbench-stack_kafka_data`, `tugbench-stack_pgdata`, and the images `tug-load-build` and `tugbench-stack-rabbitmq`. `fresh.sh` needs `tugbench-npmcache`. `tug-load-build` is also on OrbStack from before.
- The trial stack on Tug is stopped, and its restart policies are back as they were (`always`, and `on-failure` for the Redpanda console). `~/.tug/config.json` is absent. Tug is installed and stopped (the launchd agent starts it on the next command).
- OrbStack is running, with the six work containers stopped and untouched. Nothing ran in `/Users/kratos/Desktop/PB`.
