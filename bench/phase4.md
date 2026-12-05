# Tug phase 4: bind mounts

- Date: 2026-12-05. Same Mac: M4 Pro, 12 cores, 24 GB, macOS 27.0.1, on mains power.
- Tug ran with 4 CPUs and 8 GiB unless a line says otherwise. OrbStack has 12 CPUs and 12 GiB. The user's six work containers on OrbStack stayed stopped the whole time.
- Workload: the large npm project from phase 0 (`bench/tmp/proj-large`, 44,439 files, 712 MB in node_modules), npm cache in the `tugbench-npmcache` volume, `npm ci --prefer-offline`.
- `bench/scripts/tug/bind_bench.sh` runs one npm ci warm-up, then 3 timed npm ci, then find and tar 3 times each, and prints medians. The first find and tar after npm ci are cold (nothing cached in the guest), the next two are warm, so the median is a warm run. Times are measured inside the container.
- Raw output is in `results/phase4/`.

## Result

| | npm ci, bind | npm ci, volume | find, bind | tar, bind |
|---|---|---|---|---|
| Native on the Mac | 4.30 | | 0.28 | 14.2 to 16.8 (bsdtar) |
| OrbStack, phase 0 baseline | 6.89 | | 0.281 | 1.67 |
| OrbStack today, `bind_bench.sh` | 6.15 | | 0.268 | 1.40 |
| OrbStack today, `05_bindmount.sh` | 7.63 to 7.87 | 5.10 to 5.25 | 0.34 to 0.37 | 2.15 to 2.39 |
| Tug before (Homebrew libkrun 1.19.8) | 13.44 | 5.6 | 1.48 | 8.65 |
| Tug after, `bind_bench.sh` | 7.53 | | 0.210 | 1.89 |
| Tug after, `05_bindmount.sh` | 7.56 to 8.21 | 5.67 to 6.23 | 0.21 to 1.18 | 1.77 to 3.35 (first 9.42, cold) |

Seconds, medians of 3. The Tug 05 run had one noisy round (volume tar 1.48 s against 0.23 to 0.32 in the others), so read its ranges loosely. `05_bindmount.sh` interleaves bind, volume and native runs with no warm-up, which is why its bind numbers are higher on both sides. The phase 0 starting point for Tug (13.6, 1.81, 10.85) matches the Homebrew row within noise.

Tug now beats OrbStack on find. It is 1.4 s (22%) behind on npm ci and 0.5 s behind on warm tar. A faster tar (1.06 s) was measured and dropped because it broke open files, see change 10. The remaining npm time is explained below.

## How a request is served now, and the breakdown

`bench/scripts/tug/fs-stats.patch` (measurement only, never shipped) counts every FUSE request by opcode with its host time. `fs_breakdown.sh` prints the counts around npm ci, find and tar, two micro probes, and `strace -c -w` from the guest.

Before (source build, no patches, `02_breakdown_unpatched.txt`), npm ci sent 570,934 requests. The host was busy for 8.7 s of the 13.5 s run and woke the fs worker thread 89,370 times:

| Opcode | Requests | Host time | Each | Note |
|---|---|---|---|---|
| CREATE | 44,439 | 3.36 s | 75.6 us | APFS create, xattr for owner and mode, then a full LOOKUP |
| LOOKUP | 199,016 | 2.11 s | 10.6 us | 100,439 of them for names that do not exist |
| WRITE | 111,359 | 1.19 s | 10.7 us | 2.5 per file |
| GETXATTR | 44,348 | 0.63 s | 14.2 us | security.capability probe after every create, always ENOATTR |
| RELEASE | 44,577 | 0.52 s | 11.7 us | |
| MKDIR | 6,060 | 0.49 s | 80.3 us | |
| GETATTR | 16,515 | 0.29 s | 17.4 us | |
| FLUSH | 44,574 | 0.03 s | 0.7 us | still a full round trip each |

Probes in the guest: `stat()` of a missing name took 32.7 us (2.2 us of it on the host), and `open()` plus `close()` took 81 us. The difference was the trip: the vCPU writes the queue notify register, an eventfd wakes the fs worker thread, the worker answers and raises an interrupt, and the guest's request was only completed by a kernel work item scheduled after the interrupt.

After the kept changes (`25_breakdown_after_11.txt`, before changes 8 to 10, which do not change npm ci): 367,473 requests, 0 worker wakeups, missing name `stat()` 2.5 us, `open()` plus `close()` 5.5 us.

| Opcode | Requests | Host time | Each |
|---|---|---|---|
| CREATE | 44,439 | 3.98 s | 89.5 us |
| WRITE | 111,359 | 2.07 s | 18.6 us |
| GETATTR | 45,710 | 1.08 s | 23.7 us |
| RELEASE | 44,577 | 0.73 s | 16.4 us |
| LOOKUP | 61,290 | 0.67 s | 10.9 us |
| MKDIR | 6,060 | 0.61 s | 100.9 us |

### Where the npm ci time goes now

- Host busy time is 9.2 s in a 7.6 s run, spread over the 4 vCPU threads that now serve requests. CREATE alone is 4.0 s.
- CREATE is slow on APFS itself, not in Tug. A C program on the Mac that creates, writes and closes files from 4 threads at once takes 116 to 129 us per file per thread (`create` micro benchmark, deep path or dirfd relative made no difference). One thread takes about 20 us. npm writes from libuv's 4 threads, so it hits exactly this contention. Each create then needs the owner and mode xattr (one `fsetxattr`).
- Per file npm sends CREATE, 2.5 WRITE, about 1 GETATTR, RELEASE and a LOOKUP or two. Each is a separate exit from the guest; the round trip itself costs about 2 to 5 us now, the rest is APFS.
- More guest threads do not help: `UV_THREADPOOL_SIZE` 8 made npm ci 9.0 to 9.3 s and 16 made it 9.5 to 9.7 s, against 7.4 s at 4. 8 and 12 vCPUs gave 8.08 and 8.07 s against 7.5 s at 4.
- How OrbStack gets 1.4 s more out of the same APFS work is not known. Answering writes before they reach the Mac file would do it, but that is the writeback cache this phase rules out for freshness, so it was not tried.

### fs worker ProcessType and QoS

Change 1 moved request handling out of the fs worker thread into the vCPU thread that sends the request. After it the worker woke 0 times in every breakdown, so the worker's QoS no longer affects bind mount speed. The vCPU threads take the process's QoS; changing it was not tested. ArcBox's spin-before-sleep idea is moot for the same reason: when the vCPU returns to the guest, the request is already answered.

## Every change tried

One change at a time, in the order of the research ranking, each measured with `bind_bench.sh` (3 runs after a warm-up). npm, find and tar are medians in seconds.

| # | Change | Where | npm | find | tar | Kept |
|---|---|---|---|---|---|---|
| | Homebrew libkrun 1.19.8 | | 13.44 | 1.48 | 8.65 | baseline |
| 0 | Same version built from source, no patches | `vendor/libkrun/build.sh` | 13.62 | 1.66 | 9.67 | yes, same within noise |
| 1 | Serve requests in the vCPU thread that notifies the queue | libkrun 0001 | 10.87 | 1.43 | 8.03 | yes |
| 2 | Complete a request right after the notify instead of from a work item | kernel `virtio-fs-complete-on-submit` | 9.24 | 1.07 | 4.41 | yes |
| 3 | No FLUSH (answer ENOSYS once, the guest stops sending it) | libkrun 0002 | 9.42 | 1.08 | 4.28 | yes, 44,574 round trips gone; npm within noise |
| 4 | Remember the owner and mode xattr per inode while ctime is unchanged | libkrun 0003 | 8.99 | 0.77 | 3.84 | yes |
| 5 | Negative entries: cache "no such name" in the guest | libkrun 0004 | 8.50 | 0.74 | 3.48 | yes |
| 6 | Cache times: 5 s to 1 s | libkrun 0005 | 8.55 | 0.87 | 3.47 | no, see 6b |
| 6b | Cache times: 0.5 s | libkrun 0005 | 8.46 | 0.96 | 3.51 | yes, same speed as 5 s, keeps the 1 s promise |
| 7 | Keep file pages across opens (KEEP_CACHE) | libkrun 0006 | 8.59 | 0.47 | 1.92 | yes |
| 7b | Same, plus readdir cache: libkrun dropped O_DIRECTORY, so directories never got CACHE_DIR | libkrun 0006 | 8.14 | 0.218 | 1.92 | yes |
| 8 | No security.capability probe after create | kernel `fuse-new-file-no-capability-probe` | 8.08 | 0.48 | 1.98 | yes, GETXATTR 44,348 to 8 (measured before 7b) |
| 9a | CREATE answers from fstat, no LOOKUP | libkrun | 8.10 | 0.47 | 1.91 | no gain alone, folded into 9b |
| 9b | Keep the remembered owner through the create and writes | libkrun 0007 | 7.87 | 0.215 | 1.92 | yes |
| 10 | Open read-only files on the host only at the first read | libkrun | 7.90 | 0.208 | 1.29 | dropped: open files broke |
| 10a | Same, but check access() at open | libkrun | 7.85 | 0.250 | 2.10 | dropped: no gain |
| 11 | Trust a valid positive dentry for mkdir and O_EXCL create | kernel `fuse-trust-dentry-for-exclusive-create` | 7.37 | 0.209 | 1.06 (with 10) | yes, about 94,000 LOOKUPs gone |
| 12 | Close released files on a separate thread | libkrun | 7.35 | 0.216 | 1.16 | no, within noise |
| 13 | Keep a directory's mode and owner valid when its entries change | kernel | 7.38 | 0.245 | 1.07 | no, within noise |
| 14 | Attributes not cached (timeout 0) | libkrun | 14.73 | 0.440 | 3.97 | no, twice as slow |
| 15 | Attributes cached 0.1 s, names 0.5 s | libkrun 0005 | 7.39 | 0.206 | 1.93 | yes, for git (see correctness) |
| 16 | Names and attributes both 0.1 s | libkrun | 7.55 | 0.247 | 2.04 | no, a little slower |
| 17 | Regular files' attributes not cached, directories 0.1 s | libkrun | 8.07 | 0.350 | 4.03 | no, tar twice as slow |
| 18 | Removed files answer ESTALE, open files answer through their handle | libkrun 0008 | 7.50 | 0.205 | 1.91 | yes, correctness (measured with 19) |
| 19 | New entries take the group of a set-group-ID directory | libkrun 0009 | 7.50 | 0.205 | 1.91 | yes, correctness |
| 20 | Keep cached pages only if mtime is unchanged since the last open | libkrun 0010 | 7.56 | 0.248 | 1.90 | yes, correctness |
| | Final build, 10 libkrun and 3 kernel patches | | 7.53 | 0.210 | 1.89 | |

Also measured and dropped:

- Host halt polling for 50 us before a vCPU sleeps: the cross-vCPU wake round trip stayed at 15.3 us.
- 12 vCPUs with change 7: npm 9.17, tar 2.99, slower than 4. With the final build: 8 vCPUs 8.08 / 0.230 / 1.06, 12 vCPUs 8.07 / 0.213 / 1.09 (with change 10 in), against 7.4 at 4.
- Writeback cache: not built. With it the guest trusts its own size and mtime of regular files over the host's, so an edit made on the Mac would not show.

Change 10 made warm tar 1.29 s, and with change 11 1.06 s, against OrbStack's 1.40. It was dropped: a file the Mac replaced between a guest's open() and its first read failed that read, where Linux reads the old file. `fresh.sh` caught it, a held descriptor read gave ENOENT. Opening on the host is the 0.8 s that tar now spends over OrbStack (OPEN is 44,340 requests at 15 us on the host).

Kept patches are in `vendor/libkrun/patches/` (0001 to 0010) and `guest/kernel/patches/` (`virtio-fs-complete-on-submit`, `fuse-new-file-no-capability-probe`, `fuse-trust-dentry-for-exclusive-create`). Each starts with what it does, why and what it gained. The dropped ones are not in the tree, except change 10, kept for reference in `bench/scripts/tug/dropped/`.

## Correctness

`bench/scripts/tug/fresh.sh` (helpers in `bench/scripts/tug/fresh/`), output in `results/phase4/40_fresh.txt`, run on the final build. Every "seen" check polls in parallel from a new process every 20 ms and passes only if every check of that change held within 1 s of the change, counted on the Mac from before the change to the end of the `docker exec`.

64 checks, 0 failures.

| Item | Result |
|---|---|
| Mac create, edit in place, save by rename, rename, delete, seen by new `cat`/`ls` processes in the container | pass, 0.05 to 0.54 s (rename and delete of a cached name take up to the 0.5 s name time) |
| Same, seen by one long-running stat poller (size and mtime), a reread poller, and a held open descriptor | pass, 0.002 to 0.48 s |
| Container create, edit, save by rename, rename, delete, seen on the Mac (new processes, stat poller, reread, held descriptor) | pass, under 0.16 s |
| Missing name looked up, then created on the Mac | pass, 0.08 s; a removed and remade directory 0.54 s |
| git status after a Mac edit of the same size, after checkout and a new file, commit in the container clean on the Mac | pass |
| git: same-size Mac edit in the same second as the commit, 20 tries | pass, 20 of 20 |
| npm ci on the bind mount, then `require('express')` and `require('next')` in the container and `require('express')` on the Mac | pass, 44,439 files on both sides |
| Hard link and symlink made in the container, on the Mac: same inode, link count 2, symlink target, dangling symlink, symlink to a directory, Mac edit seen through the hard link, data kept after the other name is removed | pass |
| Modes and owners, root and uid 1000, setuid cleared by a write, setgid directory, umask, read-only file refuses uid 1000: identical to a named volume | pass (after patch 0009) |
| Mac `chmod` seen in the container | pass, 0.12 s |
| flock and fcntl locks between two containers | pass both ways |
| inotify (`fs.watch`), chokidar, nodemon for changes made in another container | pass |
| chokidar polling, `nodemon -L` for a Mac change | pass |
| `fs.watch`, chokidar and nodemon without polling for a Mac change | 0 events (reported, not a pass condition) |
| 32 MiB written and fsynced to the bind mount, then `kill -9` of tugd: on the Mac with the same sha256; data written without fsync also there | pass |
| 32 MiB fsynced to a named volume, `kill -9`, restart: same sha256 | pass |

The same-second git test printed "fatal: unable to get current working directory" ten times on the Mac side while it deleted and remade its repo; the checks themselves passed.

### Bugs the script found, all fixed in this phase

- A same-size Mac edit made in the same second as the commit, with git polling in the guest, was missed by git for good in 1 of 10 tries at a 0.5 s attribute time and in 4 of 20 at 0.1 s: git read the old pages, found them equal to the index and stored the new mtime as clean. Patch 0010 drops a file's cached pages when its mtime changed since the last open. Then 40 of 40, and 20 of 20 in `fresh.sh`. OrbStack: 10 of 10.
- After the Mac replaced `.git/index` (git writes a new file and renames it), git in the guest got ENOENT for up to 0.5 s, took that as an empty index, and committed a tree with only the new file. Patch 0008 answers ESTALE for an inode whose host file is gone, and the Linux VFS looks the name up again and retries, as it does for NFS.
- A process holding a file open got ENOENT from read() once the Mac replaced the file, because getattr() ignored the handle. Patch 0008 answers from the open handle. This was there before phase 4 too.
- `chmod 2750 d; chown 1000:50 d` lost the set-group-ID bit, and files created in such a directory did not take its group. Patch 0009. Also there before phase 4.

### Notes

- Mac side changes and fs events: inotify inside the VM works across containers (2 events for one change from another container), but a change made on the Mac gives 0 events to `fs.watch`, chokidar and nodemon in their default mode. In polling mode (`usePolling`, `nodemon -L`) the Mac change is seen. FUSE has no way for libkrun to tell the guest about host changes without an FSEvents watcher, which was out of scope.
- The modes check runs the same steps as root and as uid 1000 on the bind mount and on a named volume (ext4) and compares the listings. On the Mac, files the container made are owned by the Mac user with mode 0600 or 0700, and the Linux owner and mode live in the `user.containers.override_stat` xattr.
- Ownership as seen by the guest for Mac files: 501:20 with the Mac mode. A Mac `chmod` showed in the container after 0.47 s.

## Acceptance on the final build

`41_final_acceptance.txt`, `42_final_memory_return.txt`.

| Test | Result |
|---|---|
| Cold `docker ps` from no process | 0.480, 0.525, 0.480 s; `tug stop` 30 to 32 ms |
| `echo hi \| docker run -i alpine cat`, 64 MiB through sha256sum, `exec -i`, `build -` | pass, same hash as on the Mac |
| `attach` with piped input | prints both lines, then waits like Docker and OrbStack do (phase 3) |
| Published port 18080 from the Mac | HTTP 200 |
| Outbound from a container | ok |
| Memory return | 5.8 GB peak to 0.86 GB in 60 s on its own |

## Memory at 12 CPUs

The six service stack (`bench/compose/stack`), idle 2 minutes after `up --wait`, then `01_memory.sh 3` and `02_idle_cpu.sh 3 60` (`53_`, `54_`, `55_stack_*.txt`). The OrbStack side is a `tugbench-stack` copy of the same compose file on remapped ports, removed afterwards with its volume and its built rabbitmq image. The user's real stack stayed stopped.

| | Tug 12 CPUs, 12 GiB | Tug 4 CPUs, 8 GiB | OrbStack copy, 12 CPUs, 12 GiB |
|---|---|---|---|
| Host memory, vmmap physical footprint | 3.0 to 3.1 GB | 2.6 GB | 2.3 to 2.5 GB helper + 0.12 GB app |
| Host CPU, % of one core, 3 x 60 s | 9.17, 9.09, 8.76 | 7.84, 7.74, 6.79 | 9.53, 9.56, 9.42 |
| Guest used (free -m) | 1087 MB | 997 MB | |

Tug now uses less CPU than OrbStack at 12 CPUs, and its memory at 4 CPUs is close, but at 12 CPUs and 12 GiB it holds about 0.6 GB more than OrbStack.

Why (`50_`, `51_`, `52_mem_diag_*.txt`, from `mem_diag.sh`):

| | 12 CPUs, 12 GiB | 12 CPUs, 8 GiB | 4 CPUs, 8 GiB |
|---|---|---|---|
| tugd footprint | 2.9 to 3.0 GB | 2.7 GB | 2.5 GB |
| Guest free in blocks under 2 MiB (orders 0 to 8) | 0.45 to 0.55 GB | 0.40 GB | 0.28 GB |
| Pages in per-CPU lists | 29 to 53 MiB | 48 MiB | 33 MiB |

- About 0.2 GB comes from the CPU count and 0.3 GB from the memory size. The kernel's page array alone grows by 64 MB from 8 to 12 GiB.
- Phase 3 guessed the rest was freed memory in pieces too small for free page reporting (which reports 2 MiB blocks). That is not it: lowering `page_reporting_order` to 2 (16 KiB) at run time, and compacting memory, left the footprint at 3.0 GB. The small free pieces were most likely never touched, so they cost the Mac nothing.
- Per-CPU page lists hold 30 to 50 MiB, too little to matter.
- The footprint is 1.6 GB above what the guest uses at 12/12 and 1.2 GB above at 4/8. vmmap shows only 0.92 GB resident in the guest memory region, so most of the footprint is memory the Hypervisor framework accounts to the process outside the mapped regions. I could not split that further without root, and found no cheap fix. Nothing was changed for memory in this phase.

Memory return after a 4 GiB load on the final build: peak 5.8 GB, back to 0.86 GB within 60 s with no action, and the same 4 GiB fill worked again afterwards (`42_final_memory_return.txt`).

## Commands

```
vendor/libkrun/build.sh                     # or ./build.sh, which runs it
guest/kernel/build.sh                       # guest kernel with guest/kernel/patches
bench/scripts/tug/bind_bench.sh <label> 3   # npm ci, find, tar on Tug
DOCKER_CONTEXT=orbstack bench/scripts/tug/bind_bench.sh <label> 3
DOCKER_CONTEXT=tug PROJ_SET=large bench/scripts/05_bindmount.sh 3
bench/scripts/tug/fs_breakdown.sh <label>   # needs fs-stats.patch applied to build/libkrun
bench/scripts/tug/fresh.sh                  # correctness
bench/scripts/tug/mem_diag.sh               # guest free memory by order, next to tugd's footprint
bench/scripts/tug/stack_like_for_like.sh 12 12288
```

## Installed on the Mac

- `rustup` 1.29.3 from Homebrew, with the stable toolchain (rustc 1.100.1) from `rustup default stable`. Used to build libkrun.
- Homebrew `libkrun` 1.19.8 is still installed from phase 1 and no longer used by Tug.
- On OrbStack: `node:24` was pulled for the comparison runs, and the `tugbench-npmcache` volume was created. Both removed at the end, see Cleanup.

## Caveats

- 3 runs per row. Run to run spread is about 0.1 to 0.3 s on npm ci, so rows within that are equal.
- Breakdown host times come from a build with `fs-stats.patch`, which adds two clock reads per request.
- OrbStack's 05 run happened while Tug was idle, and Tug's while OrbStack was idle. Spotlight (`mds_stores`) and Burrow used 20 to 40% of a core during several runs.
- The npm comparison is still a loss. Native APFS create contention sets a floor near what Tug reaches; OrbStack's way around it is not known.

## Cleanup

- Removed on Tug: the `tugbench-npmcache` and `tugbench-app` volumes and the `tugbench-node-strace` image. The `tugbench-stack` volumes and rabbitmq image from phase 3 are still in `~/.tug/data.img`.
- Removed on OrbStack: the `tugbench-npmcache` and `tugbench-app` volumes, the `node:24` image, and the `tugbench-stack` copy with its volume, network and built image. `tugbuild-cache` is kept. `docker ps -a` names and `docker volume ls` match the snapshots from the start (`orb_ps_before.txt` and `orb_ps_after.txt`, `orb_vol_before.txt` and `orb_vol_after.txt`); the six work containers are still Exited.
- `~/.tug/config.json` removed (it did not exist before). `tug uninstall` ran; no `tugd` process, nothing in `launchctl list`, no `tug` docker context, the current context is still `orbstack`.
- Interfaces: at the start there were bridge0, bridge100, vmenet0 and vmenet2. At the end bridge0, bridge100 and vmenet0 to vmenet7. vmenet1 and vmenet3 to vmenet7 are down and in no bridge. A check at the end (install, start, stop, `kill -9`, uninstall) left no new interface each time, so I cannot tell which VM start of the day left them (Tug restarts or the OrbStack stack copy). Reading their owner needs root.
