# Bind mount creates and Mac to container throughput

- Started 2026-12-06. Same Mac: M4 Pro, 8 performance and 4 efficiency cores, 24 GB, macOS 27.0.1, mains power.
- Branch `perf/bind-and-net`, worktree `/Users/kratos/hehe/tug-perf`. A third VM runs by hand from this worktree with `TUG_HOME=~/.tug-perf` on 192.168.233.0/24, 4 CPUs, 8 GiB (`bench/scripts/tug/perf_vm.sh`).
- On `integration/stable` this branch's libkrun patches are 0016 to 0021, because the guest memory count patch from `fix/memory-return` took 0015. The numbers below are the new ones, except where they name a build or fork branch of `perf/bind-and-net` itself.
- Two other agents were using the Mac during every measurement below (an x86 emulation VM and a memory sampling VM, plus their OrbStack containers). The load average is given with each number. **Every timing in this file is provisional until it is rerun on a quiet machine.** Counts (requests, calls per file) do not depend on load.
- Workload: `bench/tmp/proj-large`, 44,445 files in 6,061 directories, 612 MB, median file 950 bytes. `npm ci --prefer-offline`, npm cache in the `tugbench-npmcache` volume.

## Part A: creating files on a bind mount

### A1. What the Mac does per created file: Tug against native npm

Tool: `bench/scripts/tug/syscount/syscount.c`, a `DYLD_INSERT_LIBRARIES` interposer that counts every file call with its time. For Tug it is inserted into `tugd` and `fs-stats.patch` files each call under the FUSE opcode being served (`bench/scripts/tug/fs_calls.sh`). For native npm it is inserted into node (the nodejs.org binary allows it).

Native `npm ci` on the Mac (4.79 s with the counter, load 5):

| Call | Count | Per file | Each | Total |
|---|---|---|---|---|
| `lstat` | 141,184 | 3.2 | 5.1 us | 0.71 s |
| `mkdir` (most answer EEXIST) | 103,999 | 2.3 | 7.8 us | 0.82 s |
| `open` | 47,915 | 1.08 | 73.5 us | 3.52 s |
| `write` | 82,773 | 1.86 | 27.2 us | 2.25 s |
| `close` | 47,774 | 1.07 | 22.4 us | 1.07 s |
| all | 426,000 | 9.6 | | 8.4 s of thread time |

No `fstat`, `chmod`, `utimes` or xattr call per file. npm's four libuv threads spend 8.4 s inside these calls in a 4.8 s run.

Tug before this work, one `npm ci` (8.7 s with both counters, load 9), from `fs_calls.sh`:

| Request | Count | Host time | Each | Mac calls for one request |
|---|---|---|---|---|
| CREATE | 44,439 | 3.32 s | 74.8 us | `lstat` of the parent 4.6, `open` 54.0, `fstat` twice 2.2, `fchmod` 9.7 |
| WRITE | 111,359 | 2.21 s | 19.8 us | `pwritev` 14.8, `fstat` twice 2.4 |
| GETATTR | 55,779 | 0.96 s | 17.3 us | `lstat` 4.8, `getxattr` 14.9 on 3 of 4 |
| RELEASE | 44,577 | 0.87 s | 19.5 us | `close` 16.7 |
| LOOKUP | 62,084 | 0.56 s | 9.1 us | `lstat` 6.7 |
| MKDIR | 6,060 | 0.56 s | 91.8 us | `mkdir` 49.1, `getxattr` 15.7, `lstat` three times 12.3, `chmod` 11.7 |
| all | 327,786 | 8.53 s | | 813,252 Mac calls, 7.75 s inside them |

So Tug makes 18.3 Mac calls per file against npm's 9.6, but spends about the same thread time in them (8.5 s against 8.4 s). The extra calls are cheap ones except `fchmod`, the `getxattr` after each change of a directory, and the `close`.

The difference is where the waiting happens. On the Mac the four libuv threads wait inside the kernel while npm's main thread runs on its own core. In Tug each of those waits freezes a whole vCPU, because requests are served on the vCPU thread that sent them.

### A2. APFS itself

`bench/scripts/tug/apfs/apfsbench.c` replays the 44,445 files (create, one `pwrite`, close) from a manifest. Load average was 13 to 19 during these runs, so read them as ratios.

| Variant | 1 thread | 2 | 4 | 8 |
|---|---|---|---|---|
| Wall, plain create + write + close | 2.28 s | 1.52 s | 1.30 s | 1.69 s |
| Thread time per file | 51 us | 68 us | 117 us | 304 us |
| of it `open` | 31.8 us | 44.4 | 77.1 | 219.3 |
| `pwrite` | 12.9 | 14.1 | 25.0 | 52.8 |
| `close` | 6.7 | 9.8 | 14.9 | 31.6 |

- Creating files does not scale on APFS. Four threads finish only 1.75 times sooner than one and each call takes 2.3 times as long. Eight threads are slower than four.
- It is not a per-directory lock: threads that each take whole directories (`-d`) give the same numbers as threads sharing directories (4 threads 1.24 s against 1.30 s). The serialisation is volume wide.
- No difference within noise: `openat` on a held directory fd, `/.vol/dev/ino/name` paths, full paths; `O_EXCL` against `O_TRUNC`; `F_NOCACHE`; one write against 64 KiB pieces.
- Closing is 7 us of 51 on one thread. Handing the fd to a closer thread takes it off the creating thread (wall 1.90 s against 2.28 s on one thread, 1.28 s against 1.30 s on four). Phase 4 measured wall time of npm for this and saw noise; the gain is thread time, which in Tug is vCPU time.
- The calls Tug's server adds, on one thread, per file: `lstat` of the parent 2 to 4 us, `getxattr` of the parent 9.5, `fstat` twice 1.4, `fchmod` 13 (it is a second metadata change), `fstat` around each write 1.7. All of them: 78.6 us per file against 50.9, and on four threads 1.75 s wall against 1.28 s.
- `clonefile` 92 us per file, `link` 225 us, `copyfile` 243 us, against 51 us for create + write + close. For files of this size a clone or a hard link is slower than writing the bytes. npm does not link or clone from its cache anyway: it unpacks tarballs from `_cacache`.

Native floor for this tree: 1.3 s of wall on four threads. Tug's CREATE alone was 74.8 us of host time per file; the fastest the Mac does the whole create, write and close is 51 us on one thread and 117 us of thread time on four.

### A3. Where npm waits inside the guest

`bench/scripts/tug/npm_threads.sh` reads `/proc/<pid>/task/*/schedstat` of npm at the end of the run (4 vCPUs, load 12 to 14):

| | Run | Main thread CPU | Main thread waiting for a CPU | Each libuv thread CPU | Each waiting |
|---|---|---|---|---|---|
| Bind mount | 7.66 s | 4.15 s | 1.10 s | 2.9 s | 0.85 s |
| Container file system | 5.47 s | 4.35 s | 0.02 s | 0.66 s | 0.19 s |

The main thread needs about 4.2 s of CPU either way. On the bind mount it also sits runnable for 1.1 s behind a vCPU that is frozen in a host call, and each libuv thread spends 2.9 s "on CPU", which is the frozen time.

### A4. What OrbStack does, observed from outside

`bench/scripts/tug/fsprobe` (a Go program in a throwaway `tugbench-fsprobe` container, with `listen.py` on the Mac). OrbStack 12 CPUs, Tug 4. Load 2 to 3.

- **No deferred creation.** 2,000 of 2,000 files were on the Mac with their full size when the container's message "close() returned" arrived, and after 5,000 creates in a row all 5,000 were complete on the Mac at the "done" message. Same on Tug.
- **Writes are not buffered in the guest.** A file held open: 200 of 200 had the bytes on the Mac after `write()` returned, and again after an append, and the mtime the container read with `fstat` equalled the Mac's to the nanosecond in 200 of 200. Same on Tug.
- **Inode numbers are OrbStack's own.** A file was inode 59301 in the container and 64617591 on the Mac. Tug shows the Mac's number.
- **`link()` into a `node_modules` folder makes a separate file**, not a link: link count 1 on both sides, a different inode, and a later append to the original did not show through it. Outside `node_modules` it is a real hard link. Tug always makes a real hard link.
- **Each step is cheaper.** One thread, 4,000 files, microseconds per call in the container:

| Step | OrbStack | Tug before | Why Tug is slower |
|---|---|---|---|
| `stat` of a name that does not exist | 8.1 | 34.1 | the directory just changed, so the guest asks for its attributes again (GETATTR with `lstat` + `getxattr`), then LOOKUP |
| create | 41.6 | 56.2 | `lstat` of the parent, `fchmod`, two `fstat` |
| write 1 KiB | 8.6 | 16.5 | two `fstat` around the write |
| `fstat` of the open file | 2.9 | 8.9 | answered with `lstat` on a `/.vol` path, not `fstat` of the handle |
| close | 8.0 | 12.2 | |
| `stat` after close | 0.8 | 20.5 | directory attributes asked again |
| open for reading | 16.1 | 21.0 | |
| read 1 KiB | 3.0 | 17.9 | the pages the guest just wrote are dropped at the first open |
| close | 2.1 | 5.2 | |
| unlink | 29.1 | 50.0 | six Mac calls |
| whole cycle | 120 | 243 | |

With four threads OrbStack's create is 80 us, write 20, close 15: the same APFS contention as native. So OrbStack creates synchronously like Tug; it just makes fewer requests and fewer Mac calls per request.

- The cheapest request that reaches the Mac (`statfs`): OrbStack 2.5 us, Tug 4.3 us of which 1.4 us is the Mac's `statfs`. So a round trip is about 2.8 us on Tug.
- **Every request Tug answers on the vCPU thread also raises an interrupt** that nothing needs: 100,000 `statfs` calls raised 97,224 virtio-fs interrupts, all on CPU 0, each of which schedules a work item there that finds nothing to do.

### A5. What was built for part A

All of it removes work per request. Nothing is deferred, so what a Mac process sees and when is unchanged.

| Change | Where | What it removes |
|---|---|---|
| Reap the answer without an interrupt | kernel, `virtio-fs-reap-without-interrupt.patch` | 97,224 interrupts per 100,000 requests became 25 per 200,000. Round trip 4.3 us to 3.5 us. |
| Keep the directory's owner and mode when an entry changes | kernel, `fuse-unchanged-directory-owner.patch` | GETATTR 55,779 to 47,822 in one npm ci. `stat` of a missing name 34 to 13 us, `stat` after close 20.5 to 1.4 us. |
| List xattr names before reading the owner | libkrun 0016 | the 9.5 us `getxattr` on files that have no owner record |
| No `fstat` around writes | libkrun 0017 | two `fstat` per WRITE |
| Create with two Mac calls | libkrun 0018 | `lstat` of the parent, `fchmod`, one `fstat` per CREATE; MKDIR is `mkdir` + `lstat` |
| GETATTR through the open file | libkrun 0019 | `lstat` on a `/.vol` path when the guest sent a handle |
| Close off the vCPU | libkrun 0020 | 17 us of `close()` per file on the vCPU thread |

Mac calls in one npm ci: 813,252 before (18.3 per file), 395,579 after (8.9 per file). Native npm makes 9.6 per file.

Per step after the changes, one thread, microseconds (load average about 20, so provisional): `stat` missing 19.4, create 42.5, write 12.1, `fstat` 10.3, close 3.6, `stat` after close 0.7, open for reading 17.0, read 9.9, close 3.4, unlink 44.3. The 4,000 file cycle took 0.654 s against OrbStack's 0.513 s. With four threads Tug stays about 1.5 times OrbStack (0.44 to 0.48 s against 0.30 s) on 4 vCPUs against OrbStack's 12.

npm ci, alternating old and new builds on the same VM, 4 vCPUs, load average 13 to 20, provisional:

| Build | Runs (s) |
|---|---|
| before (patches to 0014, original kernel) | 7.77, 7.81, 7.87 |
| after (0016 to 0020, both kernel patches) | 6.72, 7.55, 6.65 |

OrbStack and native were not run again next to these, because the other agents' containers were running on OrbStack and the machine was loaded. The numbers in the task (native 4.30, OrbStack 6.15 to 6.9) are the comparison until the quiet run.

### A6. Tried and dropped

- **Yield before a synchronous request when another task wants the CPU** (kernel experiment, never committed). The main thread's wait for a CPU fell from 0.77 s to 0.26 s, the wall time did not move: 6.83, 7.04, 8.00 s against 6.90, 7.26, 7.06 s. The run is bound by the chain create, write, close per file, not by the main thread waiting.
- **Deferred creation or a write-behind journal.** Not built. OrbStack does not defer (A4), a deferred create has no real inode number to give the guest, and with the calls removed the Mac's own cost per file (A2: 51 us on one thread, more with contention) is what is left. A journal would save the wait for `open(O_CREAT)`, about 40 us of the 120 us cycle, and would break "the file is on the Mac when close() returns", which the checks in `fresh.sh` and every Mac tool rely on.
- **Buffering writes in the server until RELEASE.** Not built. It would save about 1.5 `pwritev` per file, about 12% of the per file time, and a Mac process would no longer see bytes a container wrote into a file it still holds open.
- **Clone or link on `link()`.** Not built. `clonefile` is 92 us and `link` 225 us per file on APFS against 51 us to write a small file, and npm does not link from its cache.
- **Opening files lazily.** Not built. A handle that the guest holds across a replace of the file on the Mac must keep reading the old file, and a lazy open cannot.

### A7. Open for part A

- **Why 8 and 12 vCPUs are slower than 4.** Not measured: runs with more than 4 vCPUs were not allowed while the other agents worked. What is known: every request freezes the vCPU that sent it (A3), and APFS serialises creates across threads (A2), so more libuv threads on more vCPUs add contention on the Mac and no throughput. The suspected extra cost is waking an idle vCPU for each completion. It needs `npm_threads.sh` at 4, 8 and 12 vCPUs on a quiet machine with the new kernel.
- **`stat` of a name just after an unlink in the same directory is slow** because FORGET closes the removed file's descriptor while it holds the inode table's write lock, and LOOKUP waits for it. Moving that close to the closer thread is the next step.
- **Plain `fstat(fd)` reaches the server without a handle**, so it is still an `lstat` on a `/.vol` path (10.3 us against OrbStack's 2.9).
- **The first read of a file the container itself just wrote goes to the Mac**, because the guest drops its pages when the attributes it then fetches differ from the ones it cached at write time. This is the first tar after npm ci (51,548 READ requests).
- **tar over an unchanged tree sometimes reads everything again.** The guest agent's once a minute memory return drops the whole file cache when the data disk is quiet, and bind mount work does not count as activity. That belongs to the memory work, not to this branch.
- unlink is six Mac calls.

### A8. Correctness for part A

On the final build (kernel with both patches, libkrun 0001 to 0020, tugd and agent with links): `fresh.sh` 68 of 68, `owner_users.sh` 15 of 15. Outputs in `bench/results/perf/19_fresh_final_build.txt` and `20_owner_users_final_build.txt`. No new visibility checks were needed, because no change defers anything.

## Part B: Mac to container through a published port

Scripts: `bench/scripts/tug/net_bench.sh` (throughput), `net_latency.sh` (ab as in `baseline.md`), `net_spaced.py`, `port_checks.sh`, `port_abort.sh`, `lnp/` (what a launchd agent may do on the VM network). 4 GiB per run, 4 vCPUs. Load average 3 to 17 during these runs, so every number here is provisional.

### B1. The three paths before

| Path | Mac to container | Container to Mac |
|---|---|---|
| Mac shell straight to the VM address (vmnet) | 35 to 46 Gbit/s | 43 to 46 Gbit/s |
| Published port on 127.0.0.1 (tugd, vsock relay, guest agent) | 5.6 Gbit/s | 7.0 Gbit/s |
| Container to container | not measured again (130 Gbit/s in the task) | |

The direct path is not the problem. The task's 13.7 Gbit/s did not reproduce on this branch: the guest device has TSO and checksum offload both ways with 64 KiB segments (`ethtool -k`: tx-tcp-segmentation on, generic-receive-offload on, gso_max_size 65536), and a 4 GiB transfer to a Python sink at the VM address runs at 35 to 46 Gbit/s, the same as OrbStack's published port today (43 Gbit/s). A busybox `nc` piped into `wc` as the sink gave 2.5 Gbit/s, so the sink matters more than the path.

The vsock relay is where the time goes. A sample of tugd during a transfer shows the vsock muxer thread and one vCPU busy and everything else idle: each 64 KiB vsock packet is a `recv` from tugd's Unix socket and a copy into the guest by one libkrun thread, then a copy by the guest agent into the container's socket, with a 4 byte frame header around every 256 KiB. One thread, three copies, no segmentation offload.

### B2. What macOS allows a launchd agent

`lnp/run.sh` runs the same probe from a shell and as a throwaway launchd agent (results in `bench/results/perf/10_local_network_agent.txt` and `11_local_network_shell.txt`):

| From a launchd agent | Result |
|---|---|
| connect to the VM address | No route to host |
| the same, scoped to the bridge with `IP_BOUND_IF` | No route to host |
| the same, bound to the gateway address | No route to host |
| accept a connection the VM opens, listening on every address | works, 44 Gbit/s in, 46 Gbit/s back |
| accept, listening on the gateway address only | works, 49 Gbit/s in, 46 Gbit/s back |

So local network privacy blocks tugd from dialling the VM and does not block the VM from dialling tugd. Both directions of data then run at the direct path's speed. The Mac's application firewall was off on this machine. With it on, an unsigned tugd that listens on the gateway address may be asked about or refused; then the VM's dial fails and everything stays on vsock as before.

### B3. What was built

**Links.** When a relayed connection (a published TCP port or the Docker socket) has moved 1 MiB, the guest agent dials tugd over the VM network and both ends move the rest of the connection to that TCP connection, each direction at its own frame boundary. The first megabyte and every short connection stay on vsock.

- tugd listens on the gateway address on a port the system picks and gives the agent the address and a random 256 bit key over vsock. A link starts with the key and the name of the connection it is for. Containers and other Mac processes can reach that port too, and the key is what keeps them from posing as the VM.
- A direction that has moved to the link says so with one marker in place of a frame length on vsock. From then on the bytes are plain TCP, a half close is a real FIN, and the guest copies with Go's `io.Copy`, which uses `splice` between two TCP sockets.
- The vsock connection of a relay that used a link goes back to the pool like any other, because both directions ended at a frame boundary.
- If the dial fails or tugd cannot listen, nothing moves and the connection finishes on vsock.

Why short connections stay on vsock: a request over a link takes 0.64 ms against 0.37 ms on vsock (same burst, same nginx), because each packet goes through vmnet, tugd's frame mover and the virtio-net worker. The first version of this change gave every connection a link from a pool of idle ones; it was rejected for that, and because a closed link keeps its guest port for a minute: 100,000 short connections used every port the VM has.

**Outgoing guest sockets share their port.** dockerd could not publish a port while an outgoing connection of the VM held the same number or had held it in the last minute ("address already in use"). The agent's sockets to containers and to tugd now set `SO_REUSEADDR`, as dockerd's listener does. This was reachable before links too: the agent already dialled 127.0.0.1 from a port of the VM for every relayed connection.

**libkrun 0021, `[upstream bug]`: vsock packets for the guest overtake the ones that wait for a buffer.** Found with `port_abort.sh`: 50 clients send 1 MiB to an echo server and reset; afterwards 1 to 10 relays per round never end, on the build without any of this branch's network changes as well. The guest agent sits in a vsock write with unread data from the container behind it, tugd sits in a read of the same connection, and libkrun's counters show the guest 111 to 128 KiB past the last credit update. Linux 6.18 lets a guest send only its own buffer size (256 KiB) ahead of the last count the host gave it, libkrun updates every 128 KiB, and its waiting list delivers an older update after a newer one, which moves the guest's view back far enough that the next update is never due. The patch delivers in order. Stuck relays over three rounds: 17 to 31 before, 5 to 8 after. **Not closed**: something else still strands a few. The next suspect is the credit request, which libkrun builds with the count of the moment and queues later.

### B4. Numbers

Same script against both, back to back, 4 GiB, Gbit/s. Tug at 4 vCPUs, OrbStack at its own default.

| | Tug before | Tug after | OrbStack today |
|---|---|---|---|
| Mac to container, 1 stream, into `nc` (`baseline.md` method) | 5.6 | 21 to 24 | 28 to 29 |
| Mac to container, 1 stream, Python sink | not run | 26 to 36 | 43 |
| Container to Mac, 1 stream | 7.0 | 31 to 32 | 43 to 44 |
| Mac to container, 4 streams | not run | 23 to 27 | 42 |
| Container to Mac, 4 streams | 7.0 | 25 to 31 | 30 |

"Tug before" at 4 streams into `nc` printed 8.2 Gbit/s, but that run was wrong: one `nc` takes one connection, and the old relay threw the other three streams' bytes away without telling the client.

| | Tug before | Tug after | OrbStack today |
|---|---|---|---|
| `ab -c 1`, 1,000 requests, ms per request | 0.25 to 0.29 | 0.26 to 0.31 | 0.21 to 0.22 |
| `ab -c 16`, 20,000 requests, requests per second | 10,000 to 10,600 | 9,500 to 10,000 | 11,700 to 16,100 |
| failed requests in every run | 0 | 0 | 0 |
| one request every 15 ms, median ms | 1.8 to 2.0 | 2.0 | 1.7 |

The c=16 number after is 0 to 5% under the number before in alternating runs. Each relay now registers a name and sends 17 more bytes. Whether that is real needs the quiet machine.

### B5. What is left of the gap, and what would close it

A link is the direct path plus one more copy: tugd reads the client's loopback socket and writes the link. Direct is 35 to 46 Gbit/s, through tugd 26 to 36. macOS has no `splice` between sockets, so that copy stays as long as the listener on 127.0.0.1 is a process. Without it Tug would be at OrbStack's number. The ways around it all need what this branch may not use: a `pf` redirect from 127.0.0.1 to the VM (root), or a client that connects to the VM address itself.

Four streams do not scale (23 to 31 Gbit/s) because one thread in tugd moves all frames from vmnet to libkrun, one `send` per frame, and one libkrun thread moves them into the guest. Calling vmnet from libkrun's worker, or a second queue, is the next step there. Not built.

### B6. Correctness for part B

`port_checks.sh`, 12 of 12 on the final build (`bench/results/perf/16_port_checks.txt`): 64 MiB both ways with a half close and matching SHA-256 (the connection moves to a link in the middle), a container that speaks first and closes, a published port nobody listens on, 300 connections held open at once, 50 aborted clients, UDP, 20,000 requests at 64 and at 16 at once with no failure, 200 ports from the VM's own outgoing range published right after that churn, loopback only by default, every address when asked, and no sockets left in tugd.

The last check passes or fails with the stuck relays above: it failed in one of three runs of this design.

Not tested: the application firewall switched on (needs an administrator), and `portsOnAllAddresses` (the listeners did not change).

## Pending for the quiet machine

1. npm ci, find, warm tar and first tar at 4 vCPUs, before and after, next to OrbStack and native on the same day.
2. npm ci at 8 and 12 vCPUs with `npm_threads.sh`, to explain the scaling.
3. `net_bench.sh 3 4 direct` and `net_latency.sh 5` against both, for final tables.
4. The c=16 difference in B4.

## Where the patches are kept

- Tug: branch `perf/bind-and-net`.
- libkrun fork, new branch `perf/bind-and-net`: the pinned commit c4d283c plus patches 0001 to 0020, one commit each, head 5a16c003. Its tree equals the tree `vendor/libkrun/build.sh` produces (e14275bc).
- Linux fork, new branch `perf/bind-and-net`: tag v6.18.66 plus the eight kernel patches in build order, one commit each, head f18d274d. The 19 files it changes have the same content as the tree the kernel build patched.

## State left for the quiet run

The VM is stopped. `~/.tug-perf`, the docker context `tug-perf`, `bench/tmp/` (project tree, npm cache copy, probes) and the build outputs under `build/` are kept so the final tables can be taken without rebuilding. `build/guest/rootfs.img` holds the new agent, put there with `debugfs`; `guest/rootfs/build.sh` builds the same from scratch. The kernel source tree `linux-6.18.66-perf` in the shared `tugbuild-cache` volume is this branch's own.
