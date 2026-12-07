# Reads on bind mounts and relays that never ended

- Started 2026-12-07. Same Mac: M4 Pro, 8 performance and 4 efficiency cores, 24 GB, macOS 27.0.1, mains power.
- Branch `perf/reads-and-relays`, worktree `/Users/kratos/hehe/tug-perf2`. A VM of its own, started by hand with `TUG_HOME=~/.tug-perf2` on 192.168.237.0/24, 4 CPUs, 8 GiB (`bench/scripts/tug/perf_vm.sh`). Its data disk is a copy of the stopped `~/.tug-perf` disk, so it has the same images and npm cache volume.
- **OrbStack was not running** (its VM was shut down at 01:43 the same day, after the final benchmarks). The task says never to quit or restart it and lists stopped containers that must stay stopped, so it was not started. Every OrbStack number below is the one from `bench/final-benchmarks.md`, taken on another day. Nothing here was measured against OrbStack back to back.
- The Mac was busy the whole time: load average 10 to 27, from Spotlight, Time Machine and the other jobs. Timings are given with their load and are provisional. Counts (requests per opcode, Mac calls per request, sockets held) do not depend on load and carry the conclusions.
- Workload for part A: `bench/tmp/proj-large`, 44,439 files in 6,061 directories, 612 MB. `bench/scripts/tug/read_steps.sh` runs `npm ci`, then `find`, `tar`, `find`, `tar`, each in its own container, and prints each step's seconds and its requests per FUSE opcode (libkrun built with `bench/scripts/tug/fs-stats.patch`). `fs_calls.sh` adds the Mac calls made for each opcode.

## Part B: relays that never ended after aborted clients

### B1. The cause is not in libkrun

`port_abort.sh` on the unchanged build left 0, 4 and 5 client sockets held after its three rounds. The state of a held relay, read from `lsof`, `netstat` and `sample` of `tugd`:

- `tugd` holds the client's socket in state ESTABLISHED. No process holds the other end: the client closed it with a reset.
- One thread of the relay sits in `read()` of that client socket (`Relay.copyToFrames`, Relay.swift:43), the other in `read()` of the frame header from the guest (`Relay.copyFromFrames`, Relay.swift:67). Nothing is in a write.
- So `tugd` waits for bytes from a client that no longer exists, and the echo server in the container waits for the end of input that `tugd` would send after the client's end.

The Mac never delivered the client's reset to `tugd`'s socket. It reproduces without Tug, with two plain Python sockets on 127.0.0.1 (a server that reads as fast as it can; a client that sends 1 MiB, sets `SO_LINGER` to 0 and closes; 50 or 30 clients a run; a server counts as hung when it has seen neither end of input nor an error after 6 s):

| Client | Server sees a reset | Server hangs |
|---|---|---|
| sends 1 MiB, resets at once | 3 to 7 | 23 to 47 |
| sends 1 MiB, waits 50 ms, resets | 30 | 0 |
| sends 300 KB, resets at once | 22 | 8 |
| sends 64 KiB or 2 KB, resets at once | 30 | 0 |
| sends 1 MiB, resets at once; server sleeps 2 ms or more between reads | 50 | 0 |

A reset sent while the client's data is still on its way is lost when the reader keeps up with the sender. Inferred, not captured (packet capture needs root here): the reset arrives ahead of data still queued on loopback, so its sequence number is not the next one expected; the receiver answers with an ACK instead of resetting (RFC 5961), the closed port answers that ACK with a second reset numbered for the moment of the ACK, and by the time it arrives more of the queued data has been taken, which makes the second reset an old segment that is dropped.

libkrun's vsock credit accounting was traced for the same runs (every packet to and from the guest for the agent socket, with its forwarded count; a temporary change, not kept): in 15,164 packets over 50 connections no count went backwards, no packet was dropped, and every transfer ended with its closing frame. Patch 0021 is doing its job, and what the earlier round saw left over (5 to 8 relays) is this.

Two weak spots were read in libkrun's vsock code and **not** seen to fire: `process_event()` builds a credit request with the count of the moment and the muxer thread queues it after dropping the proxy lock (unix.rs, muxer_thread.rs `process_proxy_update`), and `recv_pkt()` writes data packets straight to the guest's queue while older packets may wait on the muxer's list. Both could put an older count after a newer one. Left alone: no run showed it.

### B2. The fix

`tugd` turns on keepalive for every client it accepts on a published TCP port, with one second of quiet before the first probe (`Sources/tugd/PortForwards.swift`, `TCPForward.init`). The probe reaches a port nobody holds, the Mac answers it with a reset, and the blocked `read()` returns. A client that is alive answers the probe and nothing else changes; the interval and count of later probes stay at the system's defaults, so a client that goes quiet on a real network is given the usual ten minutes.

With plain sockets (`bench/scripts/tug/lost_reset.py`), the same 50 aborted clients: 50 of 50 servers saw the reset, 1.01 to 1.10 s after the client closed (2.30 s with two seconds of quiet).

### B3. Numbers

Client sockets `tugd` still holds two seconds after each round of 50 aborted clients, the count carried from round to round, builds alternated on the same VM (`bench/results/perf2/04_abort_old_new.txt`):

| Build | Round 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| integration/stable, first run | 0 | 4 | 5 | 6 | 6 |
| this branch, first run | 0 | 0 | 0 | 0 | 0 |
| integration/stable, second run | 1 | 4 | 5 | 7 | 8 |
| this branch, second run | 0 | 0 | 0 | 0 | 0 |

On the final build: 20 rounds in a row, 0 held after every round, and `port_abort.sh` itself 0, 0, 0 (`05_abort_20_rounds.txt`). `port_checks.sh` 12 of 12 (`06_port_checks.txt`).

Throughput and latency, the integration build and this branch alternated three times, 4 GiB a transfer, load 10 to 15 (`07_net_old_new.txt`):

| | integration/stable | this branch |
|---|---|---|
| Mac to container, 1 stream, Gbit/s | 31.2, 26.4, 30.7 | 22.7, 27.2, 31.0 |
| Container to Mac, 1 stream | 33.1, 31.8, 31.5 | 26.7, 30.5, 32.0 |
| Mac to container, 4 streams | 26.4, 21.9, 24.6 | 25.1, 23.2, 17.6 |
| Container to Mac, 4 streams | 21.6, 30.8, 29.2 | 27.3, 29.2, 23.6 |

With only `tugd` swapped and everything else the same, three alternating rounds of three `net_latency.sh` runs each (`08_latency_tugd_only.txt`): `ab -c 1` 0.282 to 0.593 ms with the probe (median 0.386) against 0.296 to 0.411 ms without (median 0.363); `ab -c 16` 5,766 to 9,917 requests per second (median 7,859) against 7,190 to 9,771 (median 8,761). The runs with the probe went first after each restart, the spread inside one build is wider than the difference, and the third round has the probe ahead on both. What the change adds is two `setsockopt` calls per accepted connection; no failed request in any run. No reduction that these runs can show; it needs the quiet machine to say more.

### B4. Open: a transfer that pauses for many seconds

Found by the mixed run, not fixed, cause not established.

- `mixed_soak.sh` on the final build, ten minutes: 46 `npm ci` runs (slowest 16.9 s), 11,238 transfers of 8 MiB read back intact, 112,380 aborted clients, 0 client sockets held at the end, nothing hung. But the slowest transfer took 29.5 s (`11_mixed_soak.txt`).
- `stall_probe.py` next to an `npm ci` loop, 400 s on the final build: 7,176 transfers, one over 1 s. It took 17.4 s, all of it one pause in the bytes coming back from the container after 2,809,456 of 8,388,608; connecting, sending and the first byte back took under 10 ms (`13_stall_probe_this_branch.txt`). Without the `npm ci` loop: 3,284 transfers in 150 s, none over 1 s.
- The same probe on the integration build, 420 s: 6,062 transfers, none over 1 s, and 832 client sockets held (`14_stall_probe_integration.txt`). One clean run of that length does not clear it: at the rate seen on this branch (2 in 18,414) a run of 6,062 is clean half the time. The two builds also do different work here. On the integration build an aborted client's relay never ends, so what the echo server sends back for it never travels; on this branch it does, ten times per transfer.
- After the runs the guest counted 11,732 TCP timeouts, 11,704 of them retransmitted SYNs, and 28,582 fast retransmits, so packets are lost between the VM and `tugd` under this load. Read in the code, not counted: `tugd` ignores the result of `send()` to libkrun's datagram socket and of `vmnet_write()` (`Sources/tugd/Network.swift`, `startMovingFrames`), and a full queue there drops the frame.
- Inferred only: the pause is on the link (the direction has moved 1 MiB by then), and 17.4 s and 29.5 s fit six and seven doubled retransmission timeouts of about a quarter second. It is not a credit stall on vsock, which would not end by itself. Next step: count the dropped frames in `tugd`, and the retransmits per connection in the guest (`ss -ti`) during a pause.

## Part A: reads on bind mounts

### A1. Where each row's time goes, unchanged build

`read_steps.sh` on the unchanged build (kernel and libkrun of `integration/stable`), load 10 to 15. Requests, with the Mac's time inside them:

| Step | Seconds | Requests | What they are |
|---|---|---|---|
| `npm ci` | 6.67 | 315,764 | CREATE 44,439 (2.59 s), WRITE 111,359 (1.60 s), LOOKUP 60,022 (0.47 s), GETATTR 45,818 (0.43 s), MKDIR 6,060 (0.34 s), RELEASE 44,577 |
| first `find` | 0.69 | 25,243 | READDIRPLUS 6,061 (0.38 s), OPENDIR 6,189 (0.11 s), READDIR 6,079, RELEASEDIR 6,189 |
| first `tar` | 3.49 | 247,108 | OPEN 44,340 (0.85 s), LOOKUP 50,581 (0.25 s), READ 51,371 (0.17 s), GETATTR 44,279 (0.16 s), OPENDIR 6,064 (0.11 s), RELEASE 44,340 |
| second `find` | 0.207 | 18,454 | OPENDIR 6,189 (0.10 s), LOOKUP 6,073 |
| second `tar` | 1.94 | 151,479 | OPEN 44,340 (0.82 s), LOOKUP 50,581 (0.24 s), OPENDIR 6,064 (0.10 s), RELEASE 44,340 |

**First `tar`.** It differs from the second by 51,371 READ and 44,279 GETATTR requests and 1.55 s. The note from the earlier round was half right: the guest does lose the pages it wrote, but for three reasons, and the first of them means most files never had a usable page at all.

1. A write that does not fill a whole page leaves the page without the uptodate mark (`fuse_fill_write_pages()`, fs/fuse/file.c). The median file here is 950 bytes, and every file's last page is partial, so the read has to ask the Mac whatever else happens.
2. The write moves the mtime on the Mac. The next attribute reply carries the new value and `fuse_change_attributes_i()` (fs/fuse/inode.c) drops the file's pages, because the server offers AUTO_INVAL_DATA and the guest cannot tell its own write from a Mac change.
3. The next OPEN finds an mtime the server has not seen at an open and answers without KEEP_CACHE (libkrun patch 0010, `do_open()` in macos/passthrough.rs), which drops the pages again.

The GETATTR requests follow from the READs: a READ marks the access time stale (`fuse_invalidate_atime()`), and tar calls `fstat()` after reading each file.

**First `find`.** One READDIRPLUS per directory, 62 us of Mac time each (80 us under the load of the call count below): `fdopendir`, then for each of 8 entries an `lstat` (3.3 us) and a `listxattr` (4.2 us). The `listxattr` is there because the owner read from a file's xattr is kept only while the ctime is unchanged, and the guest's own write moved it. Then 17 to 25 us to open each directory.

**Second `tar`.** One LOOKUP, one OPEN and one RELEASE per file. The OPEN is one `open()` on the Mac at 16.5 us; `lstat` is 3.0 us. Measured natively on the same tree, outside any VM: `open()` of an existing file 15.0 to 17.1 us (8 to 10 us on a small tree in /private/tmp), `lstat` 1.6 to 2.6 us, `close` 0.6 us. So 0.73 s of the 1.94 s is the Mac opening 44,340 files.

**`npm ci`.** 8.8 Mac calls per file. The Mac's time is in `open(O_CREAT)` (54 to 57 us each) and `pwritev` (16 to 18 us). 37,000 `listxattr` calls (0.16 s) come from GETATTR on directories whose ctime the guest's own create had just moved.

### A2. What was built

| Change | Where | What it removes |
|---|---|---|
| A write that starts a page at the end of the file leaves the page uptodate | kernel, `fuse-write-at-end-is-uptodate.patch` | the READ of every file smaller than a page and of every last page. One WRITE request now carries a write that ends in a partial page: 111,359 to 80,747 WRITE requests in one npm ci. |
| An attribute reply flagged as the guest's own write does not drop pages | kernel, `fuse-written-pages-stay.patch`; libkrun 0022 sets the flag | the page drop at the first `stat()` after a write |
| The server reads a file's times right after each WRITE and treats that mtime as known | libkrun 0022 | the missing KEEP_CACHE at the first open, and the `listxattr` of files the guest wrote |
| A directory is opened on the Mac when it is read, not at `opendir()` | libkrun 0023 | one `open()` per `opendir()` of a directory whose listing the guest still holds |
| A directory's owner survives the guest's own creates and removes | libkrun 0024 | the `listxattr` on GETATTR of a directory after each create |

What the first three trust, and what still protects a Mac change:

- The server calls a file's mtime the guest's own when it equals the mtime `fstat()` returned right after the guest's last write. A Mac program that changes the file after that moves the mtime, the flag goes away, and the guest drops the pages as before. The same for OPEN.
- Two cases slip past the comparison: a Mac change that lands between the guest's write and the `fstat()` after it (a fraction of a microsecond), and a Mac change the guest has not noticed yet when it writes to the same file itself. In both the file's pages are stale until something drops them, and `tugd` does: it reports every Mac change to the guest, which drops the file's pages whatever the server says (`fuse-report-host-changes.patch`, about 30 ms later). Without that event they would stay until the mtime moves again.
- A tool that changes a file and puts the old mtime back is not seen by the comparison, as before this work (patch 0006).
- The size is still checked first: a file that grew or shrank on the Mac loses its pages.

`bench/scripts/tug/written_pages.sh` checks this from outside: 900 files written in the container with random appends, overwrites, sparse writes, truncates and reopens read back in the container exactly as the Mac holds them, and a Mac edit of a file the container has just written (same size 20 times, longer, shorter, replaced by rename, after two container writes) is seen within 1 s. 8 of 8 on the final build (`10_written_pages.txt`). It does not prove the comparison on its own, because the change event arrives within the time one `docker exec` takes.

### A3. Counts after

`read_steps.sh` and `fs_calls.sh` on the final build (`02_mac_calls_new_build.txt`):

| Step | Requests before | after | Mac calls before | after |
|---|---|---|---|---|
| `npm ci` | 315,764 | 287,511 | 390,615 (8.8 per file) | 398,081 (9.0 per file) |
| first `find` | 25,243 | 25,175 | 207,265 | 160,213 |
| first `tar` | 247,108 | 151,483 | 248,942 | 145,415 |
| second `find` | 18,454 | 18,454 | 18,469 | 12,265 (worked out) |
| second `tar` | 151,479 | 151,476 | 151,476 | 145,415 (worked out) |

- First `tar`: READ 51,371 to 0, GETATTR 44,279 to 25. It now sends the same requests as the second.
- First `find`: `listxattr` 7.71 per directory to 0. READDIRPLUS is 52 us of Mac time (it now includes the `open()`), OPENDIR 2.9 us.
- `npm ci`: 80,747 `fstat` calls added (0.3 us each without the call counter, 1.2 us with it), 37,000 `listxattr` and 30,612 `pwritev` calls gone. Mac time for the whole run 6.03 s before and 5.53 s after, both with the call counter and at load 21 to 23.
- The second `find`'s Mac calls after are the 6,189 `lstat` at OPENDIR and 6,073 at LOOKUP; no `open()`.

### A4. Timings

Three rounds, the unchanged build and the final build alternated on the same VM (the VM restarts between them, one `npm ci` to warm up, then the five steps), 4 vCPUs, load 19 to 27 (`12_reads_old_new.txt`). Seconds:

| Step | Before | After | OrbStack, `final-benchmarks.md` | Target | Met |
|---|---|---|---|---|---|
| `npm ci` | 6.65, 8.87, 7.30 | 7.01, 6.61, 6.57 | 6.13 | level | cannot say at this load |
| first `find` | 0.82, 0.72, 0.71 | 0.60, 0.47, 0.46 | 0.28 to 0.35 | 0.35 to 0.44 | no, by 0.03 at best |
| first `tar` | 3.59, 3.36, 3.47 | 2.53, 1.80, 1.78 | 1.79 | 2.24 | yes in two rounds of three |
| second `find` | 0.272, 0.199, 0.205 | 0.110, 0.112, 0.110 | 0.255 | already ahead | |
| second `tar` | 2.65, 1.92, 1.85 | 1.89, 1.81, 1.72 | 1.36 | 1.50 | no |

Medians: first `tar` 3.47 to 1.80 s, first `find` 0.72 to 0.47 s, second `find` 0.205 to 0.110 s, second `tar` 1.92 to 1.81 s, `npm ci` 7.30 to 6.61 s. The OrbStack column is from another day and a quieter machine, so "met" is a reading, not a result.

### A5. What bounds the rows that miss

- **Second `tar`, and now the first.** Three requests per file, and the OPEN costs one `open()` on the Mac: 16.5 us of the 41 us a file takes, 0.73 s of the run. The server opens at OPEN and not later on purpose: a file a container holds open must keep reading the old content after the Mac replaces it, and only a descriptor pins the old file (`bench/perf-bind-net.md` A6). Answering OPEN without `open()` for a file the guest has cached would take the run to about 1.1 s and would turn a read after a Mac-side replace into ESTALE for whatever was not cached. Not built. The other part is the LOOKUP per file (0.26 s of Mac time): names are trusted for 0.5 s and attributes for 0.1 s, so every pass asks again. Trusting them until a change event says otherwise would remove it and would make the events the only thing between a Mac change and the container. Not built either.
- **First `find`.** Per directory: one `open()` (17 us), one `lstat` per entry (8 of them, 2.3 to 3.3 us each), `fdopendir` and `readdir` (7 us), and four requests. Measured natively on the same tree: open, list and stat by path 43.6 us a directory, with `fstatat` on the directory 39.2 us, with `getattrlistbulk` 29.7 us, of which the `open()` alone is 15 to 16 us. `getattrlistbulk` would save about 0.08 s and is the next step; it was left out because every attribute it returns has to match `lstat` exactly (a size that differs between two replies truncates the guest's pages).
- **`npm ci`.** The Mac's own time for `open(O_CREAT)`, `mkdir` and `pwritev` is 4.2 s of the run (44,439 at 54 us, 6,060 at 49 us, 80,747 at 18 us), and `bench/perf-bind-net.md` A2 shows APFS does not go faster with more threads. What Tug adds is the round trip of 287,511 requests (6.5 per file) and one GETATTR per created file for the directory's new times (46,418, 5.5 us of `lstat` each). Sending the directory's new attributes with the CREATE reply would remove those; it needs a change to the protocol on both sides and was not built.

### A6. More vCPUs

One run each on the final build with `npm_threads.sh` and the request counter, load 21 to 25 (`03_npm_by_vcpus.txt`):

| vCPUs | `npm ci` | Main thread CPU | Main thread waiting for a CPU | All threads waiting | Mac time per CREATE | per WRITE |
|---|---|---|---|---|---|---|
| 4 | 8.22 s | 4.90 s | 0.68 s | 4.32 s | 60 us (other runs; this one was hit by a stall) | 20 us |
| 8 | 7.32 s | 4.61 s | 0.00 s | 0.07 s | 71 us | 25 us |
| 12 | 7.40 s | 4.45 s | 0.00 s | 0.03 s | 76 us | 25 us |

- npm writes with four libuv threads whatever the vCPU count. On 4 vCPUs they share the CPUs with the main thread, which waits 0.7 s, and fewer than four are inside a Mac call at a time. On 8 and 12 nobody waits, all four are in a Mac call at once, and each call takes longer: 60 to 71 to 76 us per create. That is APFS serialising creates (`bench/perf-bind-net.md` A2), not a lock in libkrun: at 4 vCPUs the server's own time outside Mac calls is 1.2 us per request (5.53 s busy, 5.18 s inside calls, 285,986 requests, call counter included).
- The two effects cancel, so more vCPUs neither help nor hurt by more than the spread. These runs did not show the slowdown of the final benchmarks (6.74, 6.93, 7.08 s, one run each). Not measured: the split of the server's time at 8 and 12 vCPUs, and alternating rounds, which the load made pointless.
- libkrun serves every request on the vCPU thread that sent it (patch 0001), so there is no worker pool or queue count to tune. The two locks every request takes (`inodes`, read; `handles`, write on open and release) are held for a map lookup.

### A7. Tried, ruled out, left

- **`writeback_cache`.** Not tried. The guest would own size and mtime and ignore the Mac's, and would hold writes back, so a Mac process would not see bytes a container wrote and the container would not see a Mac change of size.
- **Longer attribute and entry timeouts, `FOPEN_KEEP_CACHE` always, no OPEN at all (`no_open`).** Each removes requests and each makes a Mac change invisible for longer or loses the check at open that patch 0010 added for git. Not built.
- **Readahead, number of queues and worker threads.** Not the bound for any row: after this work the first `tar` reads nothing from the Mac, and requests are served in the sending vCPU.
- **`getattrlistbulk` for READDIRPLUS**, **directory attributes in the CREATE reply**, **the empty READDIR that ends each listing** (6,079 round trips in the first `find`): measured above, not built.

### A8. Checks on the final build

- `swift test`: 28 tests in 5 suites pass.
- `fresh.sh`: 68 of 68 (`09_fresh_final_build.txt`). `written_pages.sh`: 8 of 8. `port_checks.sh`: 12 of 12.
- Guest kernel log: no warning, taint 0, before and after the mixed run. The lines added during it are the time sync and Docker's bridge ports.
- `mixed_soak.sh`, ten minutes: no hang, see B4 for the one long pause.

## Not done

- Any measurement against OrbStack on the same day.
- The third part of the task (single stream throughput and one request through a published port). One thing was seen on the way: the guest hands vsock 4 KiB receive buffers, so `tugd` to guest data on vsock arrives in packets of at most 3,732 bytes. That is the first megabyte of every relayed connection and every short request.
- The two counts marked in A3 as worked out, not measured: the Mac calls of the second `find` and second `tar` on the final build follow from the request counts and the calls per request measured for the first ones.

## Where the patches are kept

- Tug: branch `perf/reads-and-relays`.
- libkrun fork `kratos-respawned/libkrun`, new branch `perf/reads-and-relays`: the fork's `integration/stable` (the pinned commit plus patches 0001 to 0021) plus 0022 to 0024, one commit each, head 2a912150. Its tree equals the tree `vendor/libkrun/build.sh` produces.
- Linux fork `kratos-respawned/linux`, new branch `perf/reads-and-relays`: the fork's `integration/stable` plus the two new kernel patches, one commit each, head 02bd4992d. The six FUSE files compared have the same content as the tree the kernel build patched.

## State left

The VM is stopped and `~/.tug-perf2` and the docker context `tug-perf2` are removed. Build outputs stay under `build/` in the worktree: `build/guest/Image.new` is the new kernel, `build/guest/Image.base` the old one, `build/libkrun-out` the library with 24 patches, `build/libkrun-dev` and `build/linux-fork` the trees the fork branches were pushed from. The kernel source tree of this branch was in a Docker volume of the removed VM; `guest/kernel/build.sh` downloads and patches it again. It ran with `BUILD_CONTEXT=tug-perf2`, because OrbStack was down.

