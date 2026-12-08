# Fix batch C: memory hand-back timing, idle stop with a crash loop, disk flush modes (2026-12-07)

Branch `fix/batch-c` from `integration/stable` at 7a7c656. M4 Pro, 24 GB, macOS 27.0.1. All runs use a second tugd started by hand from this worktree with `TUG_HOME=~/.tug-fix` (context `tug-fix`, subnet 192.168.241.0/24), 4 CPUs and 8 GiB, next to the installed Tug and two other jobs' VMs. The Mac was busy throughout (load average 8 to 19), so timings are noisy; A and B always ran back to back on the same state folder.

Builds for A/B runs come from `bench/scripts/tug/fixc/variant.sh`, which copies `build/tug` and swaps only the part named (the agent goes into a copy of `rootfs.img` with debugfs, so nothing else in the guest changes). Raw output is in `bench/tmp/fixc/` (not committed).

The stack is the one from `bench/memory-return.md` (`bench/tmp/memstack`), copied to `bench/tmp/fixstack` with host ports moved to 5xxxx, the rabbitmq image built from its Dockerfile, and a fresh `cp -Rc` clone of its Postgres data for every run. Nothing pointed at `trial/` or the PB data.

## 1. Memory comes back late after load

### Root cause

`guest/agent/cmd/tug-agent/housekeeping.go`: a minute with 1,000 or more bind mount requests counted as busy, and in a busy minute `returnFreeMemory` (`memory.go`) gives back no file cache. The agent's own log for each minute (a measuring build that printed the minute's numbers and decision) and per-opcode counts from `fs-stats.patch` in tugd (`fixc/ops_delta.py`) show what happens after the load:

| Minute | Data disk | Bind mount requests | Decision | Guest file cache |
|---|---|---|---|---|
| load (pgbench) | 577 MiB | 2,276,504 | busy | kept, 1639 MiB |
| load end | 335 MiB | 1,853,474 | busy | kept |
| first after the load | 17 MiB | 11,015 | busy (bind mounts) | kept, 1669 MiB |
| second | 4 MiB | 408 | quiet | 1667 to 377 MiB |

The 5,000 to 11,000 requests of the first minute (four runs: 11,015, 9,381, 7,954, 7,727) come in one burst 15 to 30 s after the load, mostly READ (6,826 of 8,906 in the 15 s with the burst): Postgres reading its bind mounted data after pgbench. The only bind mounts in the stack are Postgres's. After that the idle stack sends 100 to 450 a minute, with occasional minutes of 1,100 to 4,500.

What real work on a bind mount sends, counted the same way over `bench/tmp/proj-large` (44,441 files in node_modules):

| | Requests | Time |
|---|---|---|
| npm ci | 319,303 and 368,322 | 9.1, 10.9 s |
| tar, cold then warm twice | 162,680, 151,737, 151,737 | 5.1, 3.5, 3.4 s |
| find | 62,718 | 0.62 s |
| cat a file, ls | 628 | 0.12 s |

### Fix

The threshold is 20,000 requests a minute. Real work sends three times that or more, even a warm tar that reads nothing from the Mac; the stack's own trickle after a load stays at about half of it.

### Numbers

`bench/scripts/tug/fixc/load_run.sh <build> <out> 6` (`mem/load_idle.sh`: fresh boot, stack up, pg_dumpall, pgbench `-i -s 20` and 60 s at 8 clients, Kafka 10,000 messages, `docker build --no-cache`, then samples every 15 s), A and B alternating. Footprint is tugd's `phys_footprint` in MB; "settled" is the last sample, 6 minutes after the load.

| Run | At load end | 1 min | 2 min | 3 min | Settled | 2 min minus settled | pgbench tps |
|---|---|---|---|---|---|---|---|
| Before, run 0 | 3219 | 3149 | 3159 | 1864 | 1750 | 1409 | 13623 |
| Before, run 1 | 2928 | 2884 | 2882 | 1860 | 1736 | 1146 | 12691 |
| Before, run 2 | 2910 | 2883 | 2886 | 1883 | 1745 | 1141 | 12741 |
| Before, run 3 | 2668 | 2625 | 2622 | 1917 | 1943 | 679 | 8863 |
| After, run 1 | 2640 | 2592 | 1924 | 1802 | 1690 | 234 | 7947 |
| After, run 2 | 3292 | 3242 | 1823 | 1747 | 1734 | 89 | 6071 |
| After, run 3 | 3356 | 3296 | 1945 | 1800 | 1699 | 246 | 7195 |

The drop now comes 75 to 90 s after the load instead of 2.5 to 3 minutes. Two minutes after the load the footprint is 89 to 246 MB above where it settles (before: 679 to 1409), so the target of 0.5 GB is met in every run. Guest used at the end was 1334 to 1381 MB in all runs.

pgbench was lower in the runs of the new build. The rule cannot act during the load: those minutes see 0.8 to 2.3 million requests and 180 to 590 MiB of disk and are busy under both thresholds, so the agent does the same thing in both builds until the load ends. The Mac's load average rose during the after runs (to 14 to 19); I take the difference for that, but did not prove it.

### What the next work costs

`bench/scripts/tug/fixc/repeat_work.sh` after a load run and 3 idle minutes, one round each (the owner asked to trim the measuring):

| | Before (1,000) | After (20,000) |
|---|---|---|
| first `pg_dumpall` after the idle | 3.41 s | 3.00 s |
| nine more, 30 s apart | 1.06 to 1.48 s, median 1.12 | 1.17 to 1.51 s, median 1.32 |
| npm ci on a bind mount, then again after a 90 s pause | 15.6, 14.2 s | 18.0, 19.2 s |

npm ci sends over 300,000 requests a minute and is busy under both rules, so its 15 to 35% difference is the Mac, not the rule; the load average was 14 to 19 during the after round. A `pg_dumpall` every 30 s sends 11,000 to 25,000 requests a minute, right at the new threshold: the agent log shows it gave back the cache twice during those five minutes (1141 to 344 MiB and 677 to 330 MiB). The dumps right after those minutes were not slower than the others (at most 1.51 s, against a cold first dump of 3.0 s), because Postgres's own data stays in its shared buffers and the dump reads little else again. So the repeat-work cost is within the noise of these runs; a workload that re-reads more than a few hundred MB from a bind mount at 10,000 to 20,000 requests a minute would pay it, and none was found.

## 2. A restart-looping container keeps the VM awake

### Root cause

While Docker waits to restart a container under its restart policy, the container reports `State.Running: true` with `Restarting: true` (moby sets Running in `SetRestarting` so that stop and rm treat it as running). The agent's `running()` in `guest/agent/cmd/tug-agent/docker.go` checked `State.Running` only, so `watch.go` reported a crash-looping container as running for good and tugd's idle stop never started.

### Fix

`watch.go`: a container counts as running when it runs, is not waiting to restart, and either Docker never restarted it (`RestartCount` 0: started by a person, by compose or at boot, which resets the count) or it has stayed up 10 s, the time after which Docker itself resets its restart back-off. A restarted container that is still within its 10 s gets a re-check timer, so it counts as soon as it has settled, with no event to wake the agent. A container started by hand counts at once, so a short `idleStopSeconds` cannot stop the VM under it. `watch_test.go` covers the rule; with the rule broken to count every running container it fails on the two crash loop cases.

### Numbers

`bench/scripts/tug/fixc/idle_stop.sh <build> <label> <docker run arguments>`: `idleStopSeconds` 60, nothing else in the VM, no Docker client after the setup; it waits up to 240 s for tugd to stop on its own.

| Container | Before | After |
|---|---|---|
| `--restart always alpine false` (crash loop) | still up after 240 s, 7 restarts | stopped 65 s after the last client |
| `--restart always alpine sleep infinity` | still up after 240 s | still up after 240 s |
| fails once, then stays up (`RestartCount` 1) | still up after 240 s | still up after 240 s |
| `docker stop` of a `restart: always` container | stopped after 63 s | stopped after 65 s |

`docker stop` already counted as stopped before: the container is exited and not restarting. Docker starts a stopped `restart: always` container again at the next boot of the VM, which is Docker's own behaviour and unchanged.

## 3. Disk flush modes

### What each mode ends in

Read in the code, and the barrier mode confirmed in a running tugd:

| `diskFlush` | libkrun mode | What a guest flush does on the Mac |
|---|---|---|
| `none` | `KRUN_SYNC_NONE` | nothing: the device does not offer `VIRTIO_BLK_F_FLUSH` (`devices/src/virtio/block/device.rs`), so the guest never sends one |
| `fsync` (default) | `KRUN_SYNC_RELAXED` | `libc::fsync` on the image (imago 0.2.6 `src/file.rs`, `sync()` with `relaxed_sync`) |
| `barrier` (new) | `KRUN_SYNC_BARRIER` | `fcntl(F_BARRIERFSYNC)` on the image (patch 0025, `barrier_fsync`) |
| `full` (new setting) | `KRUN_SYNC_FULL` | imago's `sync()` without `relaxed_sync` is `std::fs::File::sync_all`, which on Apple systems is `fcntl(fd, F_FULLFSYNC)` (Rust std `sys/fs/unix.rs`, `os_fsync`) |

`sample` of tugd for 3 s with `diskFlush: barrier` during an O_DSYNC write loop in a container (`bench/tmp/fixc/sample-barrier.txt`): every flush the block worker served went `BlockWorker::work`, `DiskProperties::sync`, `fcntl` (18 samples); no `fsync` frame anywhere in the process.

### Change

- `vendor/libkrun/patches/0025-block-barrier-sync.patch`: `KRUN_SYNC_BARRIER` (3) in `libkrun.h` and `SyncMode::Barrier`. imago 0.2.6 knows only `fsync` and `F_FULLFSYNC` and does not hand out its descriptor, so the block device keeps its own descriptor of the image for this mode and, on a flush, writes out the format's buffers and then calls `F_BARRIERFSYNC` on it. The same `DiskProperties::sync()` serves flush requests and the final sync when the device goes away. On Linux the mode is the same as `KRUN_SYNC_FULL`. imago was not patched: patching a crates.io dependency would have needed a second patched source tree in the build, and Tug's images are raw, where imago's own sync is only the file sync this replaces. The patched tree is `kratos-respawned/libkrun` branch `fix/batch-c`. All 25 patches (with `perf/reads-and-relays`' 0022 to 0024 in between) are expected to apply, since this one touches only the block device; in this branch it applied as the 22nd from a clean checkout through `vendor/libkrun/build.sh`.
- `Settings.DiskFlush` gains `barrier` and `full`; `Machine.swift` maps the four values. The README documents them.

### Numbers

`bench/scripts/tug/fixc/flush_bench.sh <build> <mode>` boots the VM with the mode set and runs, with the stack down: 2,000 writes of 4 KiB with O_DSYNC on a volume, pgbench as `07_postgres.sh` (scale 10, 8 clients, 30 s, on a volume), `docker run --rm alpine true` 10 times, and npm ci on a bind mount. Modes alternated fsync, barrier, full, two rounds. The image pull was left out: its registry was not set up and the owner asked to trim. The Mac's load average was 15 to 42 during these runs, the worst of the day.

| | fsync | barrier | full |
|---|---|---|---|
| pgbench tps, rounds 1 and 2 | 12464, 5873 | 2847, 5167 | 594, 543 |
| O_DSYNC loop, 2,000 writes | 0.120, 0.307 s | 0.174, 0.200 s | 0.563, 0.556 s |
| container start, median of 10 | 0.116, 0.122 s | 0.194, 0.136 s | 0.492, 0.490 s |
| npm ci on a bind mount | 15.4, 13.0 s | 17.2, 17.4 s | 15.9, 15.2 s |

- `full` is plain: 21 times fewer pgbench transactions than `fsync` in round 1 and 11 times fewer in round 2, about 0.28 ms per flush in the O_DSYNC loop, and container start goes from 0.12 to 0.49 s, since every start commits the file system's journal.
- `barrier` cost 12% of pgbench in round 2 and 77% in round 1, and container start was 0.194 against 0.116 s in round 1 and 0.136 against 0.122 s in round 2. With the Mac this busy, two rounds cannot tell how much of that is the barrier, and round 1 is far over the 15% the owner set. npm ci on a bind mount does not flush the disk image (an fsync there is an `fsync` of the Mac file in every mode), so its spread is noise.

Decision: the default stays `fsync`. `barrier` is available for whoever wants writes kept in order after a power loss; whether it should become the default needs pgbench and container start on a quiet Mac, three or more rounds.

## Regression gate

Final build: `./build.sh` (libkrun from a clean checkout with all 22 patches of this branch), the new agent in `build/guest/rootfs.img` written with debugfs into the `integration/stable` root file system, started with `perf_vm.sh` on `~/.tug-fix`, `diskFlush` default.

| Check | Result |
|---|---|
| `swift test` | 28 tests pass (23 in 4 suites, 5 in 1 suite) |
| `go vet ./...`, `go test ./...` (`guest/agent/build.sh`) | pass, including `TestKeepingAwake` |
| `bench/scripts/tug/fresh.sh` | 68 of 68 pass, `== 0 failures` |
| guest kernel log after fresh.sh (with its kill -9 of tugd) | 0 WARNING, call trace or BUG lines, `tainted` 0 |

## Not proved

- Task 1: that the lower pgbench in the after runs is the Mac and not the build (the rule is the same during a load, but I did not rerun on a quiet Mac). The repeat-work cost rests on one round per build.
- Task 3: the cost of `barrier` on a quiet Mac, and the image pull. Durability after a real power loss was not tested; the calls each mode makes were read in the code and, for `barrier`, seen with `sample`.
