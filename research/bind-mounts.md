# Bind mount speed: research notes

Date of research: 2026-12-04. Scope: how to make host folders shared into the Tug VM (libkrun 1.19.8, Hypervisor.framework, Linux guest 6.18.66, 16 KiB pages) faster. This file collects evidence only. It designs nothing.

How to read this file:
- `libkrun/...` paths are in the libkrun source at tag v1.19.8 (commit c4d283c2), cloned to `<scratch>/libkrun` (a scratch folder outside this repo). The repo moved from `containers/libkrun` to `libkrun/libkrun`; krunkit moved to `libkrun/krunkit`.
- `<scratch>` is a temporary session folder that may be cleared. To read the same code again: `git clone https://github.com/libkrun/libkrun && git -C libkrun checkout v1.19.8`, and `git clone https://gitlab.com/virtio-fs/virtiofsd` (read at `v1.15.0-5-g71c210f`).
- `main` means libkrun `origin/main` as of 2026-12-04 (bf41255c).
- `linux:` paths are Linux v6.18 `fs/fuse` sources, downloaded to `.../scratchpad/linux/`.
- [inferred] marks my own conclusion that no source states.
- [measured here] marks a number I measured on this Mac while writing this file (method in section 5).
- [not found] marks a search that returned nothing.
- Tug numbers come from `bench/phase2.md`, `bench/baseline.md` and `bench/results/phase2/`.

## Tug numbers to keep in view

- `npm ci`, 44,439 files on a bind mount: Tug 13.62 s, OrbStack 6.89 s, native 4.62 s (`bench/baseline.md` section 5, `bench/phase2.md` bind mounts table).
- Derived: (13.62 - 4.62 s) / 44,439 files is about 200 microseconds of extra time per file against native. [inferred, arithmetic only]
- `find` 1.81 s against 0.28 s. `tar` read 10.85 s against 1.67 s.
- Caveat on the `strace -c` evidence in `bench/results/phase2/bind_strace.txt`: the per-call times (8 to 10 microseconds for `openat` and `close`) add up to about 2.0 s for the whole `tar` run, against 10.85 s wall time. `strace -c` without `-w` reports CPU time spent in the syscall, not time spent waiting for the host. So those numbers do not measure the round trip latency. The recorded commands for that file are not in the repo (no script mentions `strace`). To measure waiting, use `strace -w -c` or `strace -T`. [inferred from how strace works; check how it was run]

## 1. libkrun virtiofs on macOS

### Shape of the server

- One virtio-fs device has 2 virtqueues: a high priority queue (index 0) and one request queue (index 1), each 1024 entries. `libkrun/src/devices/src/virtio/fs/mod.rs:35-45`.
- The device config says `num_request_queues = 1`. `libkrun/src/devices/src/virtio/fs/device.rs:77`.
- One thread named "fs worker" serves both queues. It waits on `epoll` (a kqueue shim on macOS), pops a request, runs `handle_message` to completion, pushes the reply, signals the interrupt, then pops the next. Requests are handled strictly one at a time. `.../fs/worker.rs:145-265`.
- On macOS an `EventFd` is a pipe. A guest kick is a vCPU exit, a `write` to the pipe, a `kevent` wake in the worker, a `read` of the pipe, the work, then a `hv_gic_set_spi` interrupt back to the guest. `libkrun/src/utils/src/macos/eventfd.rs:7,39-58`, `.../macos/epoll.rs`, `libkrun/src/devices/src/legacy/hvfgicv3.rs:130-136`. [the chain is read from source; its latency is not measured]
- Each fs device gets its own `PassthroughFs`, `Server` and worker, so two shares give two serial servers.
- The libkrun maintainer's answer on threads: "having multiple of them barely improved the performance in most scenarios" and "Adding multiple worker threads isn't probably the right approach. Most likely, the improvement that would actually improve the performance is doing the operations synchronously". https://github.com/libkrun/libkrun/issues/924 (comment of 2026-10-14).

### How inodes and handles are tracked (macOS)

- Inode table: `RwLock<MultikeyBTreeMap<Inode, InodeAltKey{ino,dev}, Arc<InodeData>>>`. `InodeData` holds guest inode number, host `ino`, `dev`, an atomic refcount and an `unlinked_fd`. `libkrun/src/devices/src/virtio/fs/macos/passthrough.rs:48-59,646-660`.
- There is no per-inode file descriptor. Every operation that needs the host file builds a path `"/.vol/<dev>/<ino>"` (or `"/.vol/<dev>/<parent ino>/<name>"`) and passes it to the syscall. `passthrough.rs:695-742` (`inode_to_handle`, `name_to_path`).
- Handle table: `RwLock<BTreeMap<Handle, Arc<HandleData>>>`; `HandleData` holds the inode, a `RwLock<File>` (host fd opened at OPEN) and a `Mutex<DirStream>`. `passthrough.rs:154-158,646-660`.
- A directory handle reads the whole directory into memory on the first READDIR (`dup` + `fdopendir` + `readdir` loop), then serves later READDIR calls from that vector. `passthrough.rs:72-152,783-855`.
- After the host unlinks a file, `/.vol` paths stop resolving. So `do_unlink` first opens the parent, `openat`s the child, `fstat`s it, then `unlinkat`s, and keeps the child fd in `unlinked_fd` until FORGET. `passthrough.rs:943-1046`.
- FORGET takes the inode table write lock. `passthrough.rs:1496-1508`.
- `lookup` of a missing name returns an error reply (ENOENT), not a negative entry. `libkrun/src/devices/src/virtio/fs/server.rs:198-207`.
- The `AugmentFs` wrapper in front of `PassthroughFs` allocates a `CString` and takes a read lock on every LOOKUP before delegating. `.../fs/augment_fs.rs:154-179`.
- Permission semantics: the default is `LinuxComplete`. It stores guest owner and mode in the extended attribute `user.containers.override_stat`. Every stat reads it with `getxattr`. `passthrough.rs:230-258,449-481`, `libkrun/src/libkrun/src/lib.rs:622`.
- `LinuxSimplified` reports the caller's uid and gid, so attributes cannot be cached and the device sets the attribute timeout to 0. `.../fs/device.rs:79-85`. This is why Tug's "simplified" run in `phase2.md` doubled every time.

### Host cost of each guest request (macOS host, v1.19.8, `LinuxComplete`)

Syscall counts are read from the code. Each syscall on a `/.vol` path also pays the path translation described in section 5.

| Guest request | Host syscalls | Source |
|---|---|---|
| LOOKUP | `lstat("/.vol/dev/parent/name")` + `getxattr(user.containers.override_stat)`; 2 syscalls; table read lock, write lock for a new inode | `passthrough.rs:1426-1494`, `449-481` |
| GETATTR | `lstat` + `getxattr` on `/.vol/dev/ino`; 2 syscalls (`fstat` + `fgetxattr` if an unlinked fd is kept) | `passthrough.rs:933-941`, `1829-1836` |
| OPEN | `open("/.vol/dev/ino", flags)`; 1 syscall; handle table write lock. With O_TRUNC and kill-priv, more | `passthrough.rs:857-916` |
| OPENDIR | `open(O_DIRECTORY)`; 1 syscall | `passthrough.rs:1510-1517` |
| READDIR, first call on a handle | `dup`, `fdopendir`, repeated `readdir` (getdirentries), `closedir` for the whole directory. Later calls: none | `passthrough.rs:95-152` |
| READDIRPLUS | the READDIR work, then per entry a full LOOKUP (2 syscalls plus allocations). An entry that does not fit takes a `forget` write lock | `passthrough.rs:1589-1627` |
| READ | `preadv` on the handle's fd into guest memory; 1 syscall per request, at most 1 MiB | `passthrough.rs:1747-1772` |
| WRITE | `pwritev`; with kill-priv also `fremovexattr` + `fstat` + `fgetxattr` | `passthrough.rs:1774-1827` |
| FLUSH | `dup` + `close` on the handle's fd; 2 syscalls; no effect on data | `passthrough.rs:2236-2262` |
| RELEASE | handle table write lock; the `close` happens when the last `Arc` drops; 1 syscall | `passthrough.rs:918-931,1639-1650` |
| CREATE | `open(O_CREAT)` + `fstat` + `fsetxattr` + (`set_secctx`) + LOOKUP (`lstat` + `getxattr`); about 5 syscalls | `passthrough.rs:1652-1741` |
| MKDIR | `mkdir` + `lstat` + `setxattr` + LOOKUP (2); about 5 syscalls | `passthrough.rs:1529-1568` |
| UNLINK, RMDIR | `open` parent, `openat` child, `fstat`, `unlinkat`, 2 `close`; 6 syscalls | `passthrough.rs:979-1046` |

- Kernel side, a write by a process without `CAP_FSETID` sets `FUSE_WRITE_KILL_SUIDGID` when the server negotiated `HANDLE_KILLPRIV_V2` (libkrun does). `linux:file.c:1134-1135`. Root in a default Docker container has `CAP_FSETID`, so the extra host syscalls only show for non-root or capability-dropped containers. [inferred about default container caps]
- Measured host cost of the main syscalls is in section 5.

### FUSE init: what libkrun negotiates

`init` replies with `enabled = capable & (want | supported)`. `libkrun/src/devices/src/virtio/fs/server.rs:843-940`.

Offered (`server.rs:895-912` plus `passthrough.rs:1396-1399`):
- `ASYNC_READ`, `PARALLEL_DIROPS`, `BIG_WRITES`, `AUTO_INVAL_DATA`, `ASYNC_DIO`, `HAS_IOCTL_DIR`, `ATOMIC_O_TRUNC`, `MAX_PAGES`, `SUBMOUNTS`, `HANDLE_KILLPRIV_V2`, `INIT_EXT`.
- `SECURITY_CTX` on macOS; `ALLOW_IDMAP` for `LinuxComplete`.
- From `PassthroughFs::init`: `DO_READDIRPLUS`, `READDIRPLUS_AUTO`, `PARALLEL_DIROPS`, `SUBMOUNTS`. READDIRPLUS was fixed and enabled in 1.19.8 (commits 6bd20aec, 05e3bd49; PR https://github.com/libkrun/libkrun/pull/943). `find` over a 63,224-file `node_modules` went from 3.1 s to 1.3 s there, against 1.4 s on Apple's Virtualization.framework (downstream build with a fixed owner).
- Reply fields: `max_write` 1 MiB (`MAX_BUFFER_SIZE`, `server.rs:32,933`), `max_pages` = (1 MiB - 1) / host page size + 1, which is 64 on a 16 KiB host and counts guest pages, so a 16 KiB guest like Tug's gets 1 MiB requests (`server.rs:917-919,935`; the kernel clamps to 256 pages). `max_readahead` is echoed back from the kernel. `max_background` 65535, `congestion_threshold` 49152, `time_gran` 1.
- The FUSE minor version libkrun answers is 7.27. `libkrun/src/devices/src/virtio/fs/fuse.rs:12-15`. The guest header defines features past that (for example `FOPEN_NOFLUSH` at 7.35, `FUSE_EXPIRE_ONLY` at 7.38). I did not check whether the guest gates any of the options below on the minor version the server reports. [not checked]

Left off, and why it matters:
- `FUSE_NO_OPEN_SUPPORT` and `FUSE_NO_OPENDIR_SUPPORT`: these are capability bits the kernel sends. The trait documents that the server may return ENOSYS from open to switch to no-open. libkrun never does (`filesystem.rs:365-371,645-660`, `fuse.rs:324,381`). In the guest, ENOSYS from OPEN or OPENDIR sets `fc->no_open` or `fc->no_opendir` and later opens send no message, and no RELEASE. `linux:file.c:128-162`.
- `FOPEN_NOFLUSH`: no constant for it in `fuse.rs:50-71`. The guest skips FLUSH when the open reply carries it and writeback cache is off. `linux:file.c:457-458`. The guest also skips FLUSH forever after one FLUSH returns ENOSYS (`file.c:469-485`). libkrun returns Ok for FLUSH (`server.rs:829`). So every guest `close` is a synchronous FLUSH round trip plus an asynchronous RELEASE.
- `FOPEN_KEEP_CACHE` and `FOPEN_CACHE_DIR`: only set under cache policy `Always`, which 1.19.8 never selects (`passthrough.rs:900-912`). Default `Auto` never sets them, so every open drops that file's page cache in the guest (libkrun issue https://github.com/libkrun/libkrun/issues/939, open).
- `FUSE_WRITEBACK_CACHE`: only if `cfg.writeback` is true, and the default is false (`passthrough.rs:592,630`). No C API field for it in 1.19.8, and none on main either.
- `FUSE_CACHE_SYMLINKS`: never offered. The enum documents it as "not currently supported" (`fuse.rs`). READLINK is a round trip each time. [inferred: the kernel then does not cache symlink targets, per its flag name]
- `FUSE_EXPLICIT_INVAL_DATA`: not offered; `AUTO_INVAL_DATA` is (guest compares size and mtime on getattr).
- `FUSE_DO_READDIRPLUS`: on. `FUSE_PARALLEL_DIROPS`: on. `FUSE_ASYNC_DIO`: on.
- `FUSE_EXPORT_SUPPORT`, `FUSE_POSIX_LOCKS`, `FUSE_FLOCK_LOCKS`, `FUSE_DONT_MASK`, `FUSE_SPLICE_*`, `FUSE_HANDLE_KILLPRIV` (v1), `FUSE_POSIX_ACL`, `FUSE_HAS_INODE_DAX`, `FUSE_MAP_ALIGNMENT`: not offered. `FUSE_PASSTHROUGH` is not even defined in `fuse.rs`.
- Notifications: `NotifyInvalInodeOut` and `NotifyInvalEntryOut` exist in `fuse.rs:1190-1204` but nothing sends them, and the guest driver has no queue to receive them (section 4).

### Timeouts

- Entry timeout: `Config::default()` sets 5 s. `passthrough.rs:626`. `device.rs:87-92` builds the config with `..Default::default()`, so entries are always 5 s.
- Attribute timeout: 5 s ("the value defined as default in virtio-fs"), or 0 under `LinuxSimplified`. `device.rs:79-85`.
- The returned entry carries both timeouts (`passthrough.rs:1520-1523`), and so do READDIRPLUS entries (they call `lookup`).
- No C API in 1.19.8 changes any of it: `krun_add_virtiofs`..`krun_add_virtiofs4` take a tag, path, DAX window size and semantics (`libkrun/include/libkrun.h:328-385`).
- On `main` the API changed to a builder: `krun_fs_device_set_cache_policy` (Never, Auto, Always), `krun_fs_device_set_cache_timeouts(entry_ms, attr_ms)`, `krun_fs_device_set_permission_semantics` (adds `LinuxSimplifiedFixedOwner`) and `krun_fs_device_set_fixed_owner`. `libkrun/include/libkrun.h` on main, lines 217-229 and 330-382. Added by commits 6cc876d9, a3bd0b6a, f8162594 (Oct and Nov 2026). Not in any release tag as of this research (latest tag v1.19.8; `stable-1.19.x` has later fixes but not these).
- Writeback is not exposed on main either. The maintainer: "Enabling writeback can be pretty dangerous, since you need to make sure to quiesce every virtio-fs device before shutting down the VM or you risk losing data." Issue 924, same comment.

### Why DAX fails on macOS

- `setupmapping` opens the host file `O_RDONLY` unless the guest sets `FUSE_SETUPMAPPING_FLAG_WRITE`, then `mmap(PROT_READ, MAP_SHARED)`, then asks the VMM worker to `hv_vm_map` it into the guest. `libkrun/src/devices/src/virtio/fs/macos/passthrough.rs:2729-2800`.
- Open libkrun PR https://github.com/libkrun/libkrun/pull/1056 (2026-12-02) probed `hv_vm_map` on macOS 27.2: an `O_RDONLY` file with `MAP_SHARED` is refused (error `0xfae94001`) for every permission set; `O_RDWR` with `MAP_SHARED` works and is coherent; `MAP_PRIVATE` maps but is not coherent. The result is a guest EIO on the first read fault, "Error adding memory map" in `vm.log`. This matches the "every read returns EIO" symptom in `phase2.md`. [matches; Tug's run had no log level set, so the log line is unconfirmed]
- A second DAX bug: on macOS the VMM worker thread that serves mapping requests was only started when a GPU was configured, so virtio-fs waited forever for the reply. Fixed in commit 7519abbc on `stable-1.19.x` after 1.19.8 ("libkrun: start the VMM worker thread on macOS"). `libkrun/src/libkrun/...`; see the PR text in https://github.com/libkrun/libkrun/pull/1056.
- DAX only moves file data. It removes no LOOKUP, GETATTR, OPEN, FLUSH or RELEASE, and each mapped range needs a SETUPMAPPING request. [inferred]
- Another macOS runtime saw the same class of problem on Apple's own device: "dax=always: never active on VZ. The pid-1 mount table shows rw,relatime only". https://github.com/arcboxlabs/arcbox/pull/517 (file `docs/fs-perf-limits.md`).

### Open and recently closed libkrun issues and PRs on virtiofs speed

(All in https://github.com/libkrun/libkrun. krunkit: [not found] any open issue or PR about virtiofs speed, caching, DAX or queues; its issues are about GPU, net and blk.)

| # | State | What it says |
|---|---|---|
| 924 | open | "virtiofs root: small-file metadata 10-30x slower than tmpfs and writes are write-through (1 request queue, 1 worker thread, writeback=false)". Numbers: create 1,621 files/s, stat 13,078/s, unlink 4,646/s on virtiofs against 64,161, 345,908 and 154,056 on tmpfs; 16 parallel processes reach 108,751 stat/s (about 8 times one process), "latency-bound rather than saturated". Linux host, kernel 6.12.91. |
| 933 | open, experimental | "Implement synchronous queues for virtio-fs" (`VIRTIO_FS_F_SYNC`). One extra queue per vCPU; the vCPU thread that kicks the queue runs the request itself and returns with the reply already in the ring. Build of libkrunfw in an 8 vCPU VM on an M3 Pro: 7m43s to 5m34s. `unlinkat` of 50,000 files: 161.5 microseconds to 103.2 microseconds average. 4k random read/write fio, 1 job: 10.7k to 14.1k IOPS. Covered by Phoronix on 2026-10-17: https://phoronix.com/news/Synchronous-VirtIO-FS . Guest side is a kernel branch: https://github.com/slp/linux/tree/virtio-fs-sync (commit "virtio-fs: add negotiated per-CPU synchronous queues"). libkrun side branch: https://github.com/slp/libkrun/tree/virtiofs-negotiated-syncqueues. |
| (branch) | unmerged, experimental | `VIRTIO_FS_F_DEFERRED_WRITEBACK`: the guest buffers creates, renames, unlinks and writes in a journal and replays them under pressure or at `fsync`/`sync`. Requires "The guest must exclusively own the exported directory"; "Cached attributes and positive and negative name and xattr lookups are authoritative until unmount". Kernel: https://github.com/slp/linux/tree/virtiofs-guest-cache (`fs/fuse/defer.c`, doc in `Documentation/filesystems/virtiofs.rst`). libkrun: https://github.com/slp/libkrun/tree/virtiofs-guest-cache, commit d6d66fb74e. Its commit text: "end-to-end guest validation is pending". No benchmark numbers found. |
| 939 | open | Any `open()` drops the guest page cache of that file (`CachePolicy::Auto` never sets KEEP_CACHE). |
| 972 | open PR | Adds cache policy `KeepUnchanged` (keep cache when host mtime, ctime and size match the last open). Linux backend only; macOS treats it as `Auto`. Limit stated in the PR: a host process with a writable mapping may not update mtime until flushed. |
| 940 | closed | Earlier form of 972 (replaced). |
| 943 | merged (in 1.19.8) | Fix and enable READDIRPLUS and PARALLEL_DIROPS on macOS. `find` 3.1 s to 1.3 s on 63,224 files. |
| 944 | closed, not merged | "unlink a closed file without opening it first": `rm -rf` of 63,224 files 13.4 s to 10.4 s (Virtualization.framework 8.6 s). Rejected by the maintainer: "The guest might still have an entry in its lookup cache even if we don't have an entry in `self.handles`." He added: "does the use case you're optimizing for require guest-to-host or guest-to-guest consistency...? Because in case it doesn't, I'm preparing a feature that drastically improves the file system performance and avoids complex syscall juggling." (That feature looks like the deferred writeback branch above. [inferred]) |
| 945, 1019 | merged to main | Fixed-owner semantics (`LinuxSimplifiedFixedOwner`): caches attributes because the owner is a constant. Unpack 168 s to 38 s against 36 s on Virtualization.framework; `find` 17 s to 3.1 s; `rm -rf` 39 s to 14 s (all against `LinuxSimplified`). Chown from the guest is accepted but not kept; setuid files show the fixed owner. |
| 954, 974 | merged to main | Cache policy and cache timeout setters (2.0 API). 974: with 0 ms timeouts `find` over 10,000 files takes 3.8 s instead of 0.26 s and `stat` over every file 7.3 s instead of 0.19 s; with 100 ms both stay near 0.2 s. |
| 982 | merged to main | "list xattr names before reading the owner override". Measured on APFS: per file `lstat` about 2 microseconds, `getxattr` of a missing name 11 to 23 microseconds (up to 50 under load), `listxattr` 3 to 4 microseconds. In the guest `find -type f` over 10,000 files 290-450 ms to 99-190 ms. |
| 988 | merged to main | Read-only handles of one inode share one host fd (fixes EMFILE from many processes mapping the same libraries). |
| 888 | open | A file the host replaces with `rename()` reads as ENOENT in the guest for up to `entry_timeout` (5 s) because the `/.vol/<dev>/<ino>` path stops resolving. Includes a reproducer. Suggests ESTALE so the guest re-looks up. |
| 953 | open PR | "confined macOS path resolution": a descriptor-based backend instead of global `/.vol` paths; for restricted access, with zero cache lifetimes and direct I/O, test-only for now. |
| 1056 | open PR | Read-only DAX windows HVF accepts (see DAX above). |
| 548, 693, 710 | merged / closed | macOS directory stream: preload all entries to avoid `telldir`, refresh on rewind. 548 notes `telldir` took up to 40% of host CPU in a synthetic test but the guest only gained "5-10%" because "the most of the time is spent waiting on communication between host and guest". |
| 414 | open | Podman build on libkrun about 3 s slower than vfkit (12.62 s against 9.99 s), attributed to mounted virtio-fs directories. |
| 655 | closed | `make -j16`: 11.22 s on krun virtiofs root against 6.05 s on a libvirt VM; same speed with a virtio-blk root. |
| 1049, 1050 | open | Linux backend READDIRPLUS leaks a lookup reference for each entry it does not send (macOS fixed in 943). |
| 824, 828, 864, 865, 960 | various | virtio-blk single worker and parallel reads; related only as the maintainer's pointer: "virtio-fs should hold the workload and the end result, and transient data should reside in either tmpfs or a virtio-blk backed filesystem." (issue 924). |

## 2. OrbStack: what is public

### What OrbStack says

- Blog "Truly fast container filesystems on macOS", 2024-05-22. https://orbstack.dev/blog/fast-filesystem . VirtioFS "uses the FUSE protocol, funnels requests through shared memory, and handles them on macOS" and is "one of the best options at the moment, but still far from native performance". OrbStack chose to make shared file systems fast "reducing per-call overhead by up to 10x" and rejected sync tools (Mutagen style) for "fundamental delay and consistency problems" and disk use. Results: "typically within 75-95% of native macOS performance"; node_modules test of 1614 packages, 807 MiB: `pnpm install` 12.2 s against 10.9 s native (88%), `yarn install` 9.8 s against 7.9 s (77%), `rm -rf node_modules` 4.0 s against 3.6 s (87%). The post gives no mechanism.
- Docs, architecture: "OrbStack builds on top of a modern base (VirtioFS) with custom dynamic caching and optimizations." https://docs.orbstack.dev/architecture
- Docs, volumes and mounts: "OrbStack uses the latest VirtioFS technology with additional tuning for speed"; "For best performance, use volumes when possible." https://docs.orbstack.dev/docker/file-sharing
- Release notes (https://docs.orbstack.dev/release-notes): v0.8.0 (2023-04-26) "File watching & live reload support for Docker bind mounts"; v0.14.0 (2023-07-10) "Faster bind mounts with caching and optimizations", "3x faster search, 20x faster `git status`"; v1.6.0 (2024-05-22) "True near-native file system performance: 2-10x faster"; v1.6.2 "Fixed 'No such file or directory' when macOS changes files quickly" and "Fixed file watchers not working in some cases"; v2.0 "Slightly faster file system"; v2.2.2 (2026-08-02) "Fixed file watchers missing some changes from macOS"; v2.1.0 "Fixed rare race in shared file system".

### What the maintainer (kdrag0n) wrote in issues

- Why a custom path was needed (issue 204, "Faster file sharing/bind mounts (round 1)", 2023-04-23): large-file throughput gains "possible in theory, but we can't implement them due to Apple limitations that prevent us from shipping fully custom virtualization tech." https://github.com/orbstack/orbstack/issues/204
- Test build for v0.14.0 (2023-07-04) with caching: "Up to 21x faster scanning of small files (cached), 1.3x faster uncached", "Searching through all files in 1.6k npm packages is 2.9x faster", and "Unlike Mutagen and other synchronization solutions, all of these changes should be **completely transparent** to your applications." Final release note: "10% faster `yarn install` on bind mounts (more improvements should be possible but will not in this release)".
- inotify (issue 58, 2023): first "inotify isn't supported on VirtioFS ... It's a difficult problem", then a working build: "Our implementation only uses up to ~33% of CPU under *very* high I/O load with many small files, compared to ~435% with Docker Desktop." Coverage: "OrbStack's file watching support includes all Linux FS notification APIs (inotify, fanotify, and likely dnotify)." https://github.com/orbstack/orbstack/issues/58
- Event quality (issue 235): "file modifications are occasionally being misreported as creations. These odd events are coming from macOS". https://github.com/orbstack/orbstack/issues/235
- Excluded paths (issue 739): a dev container excluded `target` and `node_modules` from watching itself; not an OrbStack bug.
- Stale caches the maintainer acknowledged: issue 1026 ("Mount caching not invalidating on new container": `ls` showed old timestamps until the file was read; reply "This will probably be fixed by some upcoming changes"), issue 797 (watchers missed `/tmp` paths), issue 2103 (file sync failing in 2.0.1, fixed 2.0.3), issue 2561 (host edits not delivered to in-container watchers in 2.2.1, fixed 2.2.2), issue 2716 (a rewound directory handle returned a stale listing, fixed 2.2.4).
- `link()` into any directory named `node_modules` (case-insensitive) creates a copy instead of a hard link. Maintainer reply: "The files are *not* copies; the actual disk usage is the same as if they were hard links. APFS disk usage is hard to measure." So OrbStack special-cases `node_modules` and appears to clone (APFS clone). [the clone part is inferred from the reply] https://github.com/orbstack/orbstack/issues/2622

### What the logs and traces show about the implementation

- OrbStack's logs print `devices::virtio::fs::macos::passthrough: refresh_nodeid: race with new lookup nodeid=NodeId(353) inserted_nodeid=NodeId(6228)`. That module path is the same as libkrun's (`devices::virtio::fs::macos::passthrough`). This is strong evidence for the guess that OrbStack's file server is derived from libkrun's, with its own `NodeId` type and a `refresh_nodeid` step. Issues 2385 and 2592. https://github.com/orbstack/orbstack/issues/2385 , https://github.com/orbstack/orbstack/issues/2592
- Issue 2592: on an external volume the VMM process leaked about one host fd per file operation, until ENFILE at about 8,000.
- The guest stack in issue 2659 (OrbStack 2.2.3) is `fuse_dir_open` to `__fuse_simple_request` to `virtio_fs_send_req` to `virtio_fs_enqueue_req`: the stock Linux FUSE and virtiofs driver. The host sample shows `vcpu7` blocked inside `open()` in 689 of 689 samples, with the guest CPU frozen. So OrbStack executes at least some file system requests on the vCPU thread (a synchronous design like the libkrun sync queue PR). Issues 2593, 2659. [inferred from the stack; the maintainer did not describe it] https://github.com/orbstack/orbstack/issues/2659
- The guest logs mention "krpc: dref failed" paths. OrbStack has its own RPC channel in the guest kernel. [inferred from a log line quoted in issue 2659]

### OrbStack's published guest kernel changes

The only public source is `https://github.com/orbstack/linux-macvirt` branch `mac-pub`. It is a squashed 2023-06-25 snapshot on Linux 6.3 ("Sorry, no public commit history for now."), so it is old. I diffed its `fs/fuse` against v6.3. The changes that matter:
- `fc->no_flush = 1;` for virtiofs mounts: no FLUSH request on close. `fs/fuse/virtio_fs.c:1339`.
- Completion of requests handled directly in the virtqueue callback instead of `schedule_work`, and `vdev->want_threaded_irq = true`. `virtio_fs.c:677,746`. [intent inferred]
- Small request buffers come from a `kmem_cache` (up to 256 bytes) and the scatterlist stack array grew from 6 to 36 entries. `virtio_fs.c:89-94,497-553,1159-1167`.
- Attribute caching with per-caller ownership: each inode remembers the uid and gid of the last requester (`fi->i_req_ugid`, `fuse_i.h:87`); the server can send sentinel uid and gid values (`FUSE_KRPC_SENTINEL_UID/GID`, `fuse_i.h:50-51`) meaning "do not override"; `fuse_dentry` revalidation forces a refresh when the calling uid and gid differ from the cached ones (`dir.c:1213-1223,1423`, `inode.c:181-187`). This is how a "caller owns every file" view can still use cached attributes. [inferred]
- A `FUSE_CREATE` with mode `0100000` is rewritten to `0100400` (`virtio_fs.c:1164`). Purpose unknown.

OrbStack also keeps a fork of `fsnotify` with a kqueue backend (`https://github.com/orbstack/fsnotify-macvirt`, commits "add event flags", "kqueue: add non-recursive watches" 2026-05-23). It is not stated that this is the bind mount watcher. [weak evidence only]

Other public OrbStack repos: `securefs` ("Secure Linux file system operations scoped to an arbitrary root directory, without chroot", Go). No server source is public.

## 3. Other runtimes

### Docker Desktop

- 4.6 (2022-03-16) introduced VirtioFS (Apple's `VZVirtioFileSystemDevice`, not their own server): "reduced the time taken to complete filesystem operations by up to 98%"; 284 MB MySQL import 3m16s to 18s; `composer install` in a large codebase 1m27s to 11s; booting a monolithic TypeScript app 1m30s to 18s. These are community-reported early preview numbers. https://www.docker.com/blog/speed-boost-achievement-unlocked-on-docker-desktop-4-6-for-mac/
- Independent: Drupal install, gRPC FUSE 93.750 s against VirtioFS 25.461 s (3 runs averaged), and 15.020 s on an M1 Max Mac Studio. Posted 2022-03-19. https://www.jeffgeerling.com/blog/2022/new-docker-mac-virtiofs-file-sync-4x-faster
- Tuning of VirtioFS in later releases (post of 2024-11-21, https://www.docker.com/blog/what-are-the-latest-docker-desktop-enterprise-grade-performance-optimizations/): 4.31 "extending attribute caching timeouts and improving invalidation processes"; 4.32 faster read and write on bind mounts; 4.33 "increased the directory cache timeout, optimized host change notifications, and removed extra FUSE operations related to security.capability attributes. Additionally, we introduced an API to clear caches after container termination". No timeout values are given.
- Synchronized file shares (4.27, 2024-02-06, Mutagen based): "create ext4-backed caches of host file system locations inside the Docker Desktop VM", "kept in sync with the host file system using the Mutagen file synchronization engine"; claim "2-10x faster file operation speeds"; you pay "to store the files twice"; about 2 million files per share; subscription feature. No benchmark data in the post. https://www.docker.com/blog/announcing-synchronized-file-shares/ , https://docs.docker.com/desktop/features/synchronized-file-sharing/
- Host to guest events (older osxfs): "integrates a mapping between macOS's FSEvents API and Linux's inotify API"; Move events become IN_DELETE plus IN_MODIFY; open, access and close events unsupported. For current VirtioFS, [not found] a design note; only the 4.33 line above.

### Lima

- `mountType: virtiofs` with `vmType: vz` on macOS 13 or later; the v1.0 plan made it the default for vz (https://github.com/lima-vm/lima/issues/971). Apple's device, no tuning knobs.
- Host to guest inotify (`mountInotify`): the host agent watches with FSEvents and the guest agent calls `chtimes`/`utimensat` on the file so the guest kernel fires inotify. https://github.com/lima-vm/lima/pull/1913 (approaches tried: chtimes, chmod). Known problems: it cannot synthesize DELETE events (cited in https://github.com/containers/podman/issues/22343 for Lima and Colima), and with about 20,000 active paths the guest's own `utimensat` echoes back as a new host event and loops (https://github.com/lima-vm/lima/issues/5784, 2026-11-10).
- libkrun support through krunkit: https://github.com/lima-vm/lima/pull/4137.

### Colima

- Uses Lima. Its own inotify daemon: https://github.com/abiosoft/colima/blob/main/daemon/process/inotify/events.go (referenced by podman issue 22343).
- Benchmarks by a user with a DDEV project on an M2 Max, 2023-12-01/02 (https://github.com/ddev/ddev/discussions/5599): larger Drupal site `./run.sh` Colima virtiofs 138.323 s, OrbStack virtiofs 98.994 s, Colima with Mutagen 62.103 s, OrbStack with Mutagen 61.841 s; `drush site:install` Colima virtiofs 14.908 s, OrbStack virtiofs 13.811 s.

### Podman machine

- Providers: applehv (Virtualization.framework) and libkrun (krunkit). The libkrun provider shares through libkrun virtiofs. Podman PR 22920 (2024-06) switched Linux machines to virtiofs by default; issue 22343 (open since 2024-04-11): no host-to-guest inotify, workaround "edit... then `touch` it in the VM". https://github.com/podman-container-tools/podman/issues/22343
- Slow stat on bind mounts (old QEMU/9p era): issue 16994 (2023-01): `npx jest -v` 1.1 s in the container against several seconds on the mount. https://github.com/podman-container-tools/podman/issues/16994
- Issue 27216: a 1.6 GB MySQL import took 59m57s on the libkrun provider against 3m32s on applehv (not a bind mount issue, shows the provider gap). https://github.com/podman-container-tools/podman/issues/27216
- krunkit: [not found] any issue about virtiofs speed in https://github.com/libkrun/krunkit.

### Apple `container`

- Uses Apple's virtiofs. Issue 2538 (open, 2026-11-18), "Faster bind mounts for metadata-heavy work (npm ci, git status)": `npm ci` of 11,060 files into a bind mount, M5 Max 4.31 s (OrbStack 1.76 s), M4 Pro 4.54 s (1.92 s), M1 6.46 s (3.01 s); into the container rootfs 1.31, 1.32 and 1.83 s; `git status` on kubernetes (32k files) 899 ms (OrbStack 234 ms) and 143 ms native. `container` 1.7.1, OrbStack 2.2.5, macOS 27.2.1. https://github.com/apple/container/issues/2538
- Issue 1097: running a coding agent in a container "crashes apps on the host system with 'too many open files'" (host fd exhaustion through the share). https://github.com/apple/container/issues/1097
- Issue 948 and #882 about disk throughput, not bind mounts.

### ArcBox (another Mac runtime, Apple's device)

Not requested, but directly relevant. Their guest kernel patch for FUSE over virtio, https://github.com/arcboxlabs/kernel/pull/17: `request_wait_answer` spins up to 40 microseconds on `FR_FINISHED` before sleeping, only for non-READ/WRITE/FLUSH/FSYNC opcodes and only on virtio transports. On an Apple VZ guest with 18 vCPUs, stock 6.18.38 against patched: stat 31.8k to 50.3k ops/s (+58%), negative lookup 23.6k to 33.0k (+40%), create and delete 4.6k to 5.9k (+28%), `find` +18%, `rm -rf` 2505 ms to 2380 ms, sequential read 3771 to 3637 MB/s (noise). Their stated cause: "every synchronous FUSE op paid a cross-vCPU round trip, device-IRQ trap, then a reschedule-IPI trap (measured **1:1** with the request IRQ), then two context switches", because ARM64 has no `TIF_POLLING_NRFLAG` and all vCPUs share one LLC domain. Ungated, the spin cost "-54%" sequential read. Notes: stat on warm native APFS ran at 605k ops/s, "no FUSE transport can approach it". Their `HZ=1000` change was done to cut container start latency (PR 14); Tug's fragment has `CONFIG_HZ_100=y`. https://github.com/arcboxlabs/arcbox/pull/517 (doc `docs/fs-perf-limits.md`).

## 4. Linux side options

Kernel: Tug runs 6.18.66 (`guest/kernel/build.sh`), 16 KiB pages (`guest/kernel/config-arm64-16k`), with `CONFIG_FUSE_DAX=y`, `CONFIG_FUSE_PASSTHROUGH=y`, `CONFIG_FUSE_IO_URING=y`. Tug already applies its own patches (`guest/kernel/patches/`), so guest changes are possible.

### Cache modes in virtiofsd terms and the FUSE fields behind them

- `--cache=auto` (virtiofsd default): entry and attribute timeout 1 s; open reply flags empty. The guest drops cached file pages on open. libkrun's `Auto` is the same but with 5 s. `virtiofsd/src/main.rs:726-731`, `virtiofsd/src/passthrough/mod.rs:1015-1050`.
- `--cache=always`: timeout 86400 s; open reply `FOPEN_KEEP_CACHE`, directories also `FOPEN_CACHE_DIR`. Pages survive opens. Same file.
- `--cache=metadata`: timeout 86400 s; files `FOPEN_DIRECT_IO` (no data caching), directories `KEEP_CACHE | CACHE_DIR`.
- `--cache=never`: timeout 0, `FOPEN_DIRECT_IO`, and READDIRPLUS off.
- libkrun main has the three policies Never, Auto, Always and the timeouts as separate settings; no `metadata` mix. Its `Always` for directories sets `CACHE_DIR` (`passthrough.rs:900-912` on v1.19.8). The virtiofsd README says of `--allow-mmap` that "this option should only be enabled when the file system has exclusive access to the directory".

### No-open

- Server returns ENOSYS to OPEN (and OPENDIR). The kernel sets `no_open`; later opens send nothing, and no RELEASE is sent. `linux:file.c:128-162`. Works for virtiofs because it is in the generic FUSE client. Flags: `FUSE_NO_OPEN_SUPPORT` (protocol 7.23 era per `fuse.h:143`) and `FUSE_NO_OPENDIR_SUPPORT` (7.29, `fuse.h:165`).
- For npm: removes OPEN and RELEASE for reads of existing files (about 2 round trips per file read). It does not help creates, because CREATE carries its own handle and the guest still sends RELEASE after it. [inferred from `fuse_file_open` and `fuse_create_open`]
- Cost on the host: libkrun READ needs a host fd, and it keeps one per handle. Without OPEN the server would have to open the host file for every READ (about 8 microseconds [measured here]) or keep a cache of fds per inode. Main already shares one fd between read-only handles of an inode (PR 988).
- virtiofsd does not implement it either (no `ZERO_MESSAGE_OPEN` use in `virtiofsd/src`).

### FLUSH

- Reply ENOSYS once and the guest never sends FLUSH again (`linux:file.c:469-485`), or return `FOPEN_NOFLUSH` in open replies (`file.c:457-458`, ignored when writeback cache is on). A guest-only change is also possible: set `fc->no_flush = 1` for virtiofs, which OrbStack does (section 2). libkrun's FLUSH is `dup` + `close`, which does nothing useful and costs 2 syscalls.
- Removes 1 synchronous request per `close` of any file. [kernel behavior verified in source; effect on wall time not measured]

### Kernel caching of lookups, attributes and negative entries

- A LOOKUP reply with `nodeid == 0` and a valid `entry_valid` is a cached negative entry. `linux:dir.c:382` ("Zero nodeid is same as -ENOENT, but with valid timeout"), `dir.c:241-243`. libkrun answers ENOENT as an error (`server.rs:198-207`), and the guest then stores the dentry with no timeout, so every repeat probe is a new LOOKUP (`dir.c:221` "For negative dentries, always do a fresh lookup", `dir.c:431-445`). [reading of kernel code; not measured]
- ArcBox measured negative lookup as a separate hot path: 23.6k ops/s on stock 6.18.38 over Apple's virtiofs (section 3).
- Entry and attribute timeouts above 5 s only change how soon the guest revalidates. Close-to-open data freshness is separate (open drops cached pages unless `KEEP_CACHE`).
- The existing Tug measurement: attribute timeout 0 doubled every number (`phase2.md`). libkrun PR 974: 0 ms timeouts make `find` over 10,000 files 3.8 s instead of 0.26 s.

### Invalidation through FUSE notify

- Kernel handles `FUSE_NOTIFY_INVAL_INODE` (2), `INVAL_ENTRY` (3), `STORE`, `RETRIEVE`, `DELETE`, `RESEND`, `INC_EPOCH` (protocol 7.44), `PRUNE` (7.45). `linux:fuse.h:663-672`. `FUSE_EXPIRE_ONLY` (7.38) marks an entry for revalidation instead of removing it.
- Virtiofs spec 1.3 section 5.11: queue 0 is hiprio, queue 1 is a notification queue "only if `VIRTIO_FS_F_NOTIFICATION` is set" (feature bit 0), then request queues. https://docs.oasis-open.org/virtio/virtio/v1.3/csd01/virtio-v1.3-csd01.html
- The Linux 6.18 virtio-fs driver has no notification queue: `enum { VQ_HIPRIO, VQ_REQUEST }` and no use of the feature bit. `linux:virtio_fs.c:36-44`, grep for "notification" finds only a comment at line 1563. The 2019 and 2021 RFC patches (Vivek Goyal, Stefan Hajnoczi) were for lock notifications and were not merged. [not found] any newer series. So with a stock kernel the server has no way to push invalidations into the guest.
- The only paths to invalidate: (a) a Tug guest kernel patch that adds the notification queue or another channel, as OrbStack has with "krpc"; (b) a guest agent that touches or opens files to force revalidation (Lima does `chtimes`; this triggers inotify but is not documented to drop dentry caches [inferred]); (c) short timeouts.
- Upstream note: virtiofsd also does not advertise the notification queue (`virtiofsd/src/vhost_user.rs:40-47`).

### READDIRPLUS

- Guest uses it when the server enables `DO_READDIRPLUS`; with `READDIRPLUS_AUTO` it is used on the first read of a directory (`pos == 0`) and when an earlier lookup advised it. `linux:readdir.c:16-30`, `dir.c:30-35`. Each reply entry carries attributes and a nodeid (with entry timeouts), so the guest creates inodes and dentries without a LOOKUP per name.
- Already enabled in libkrun 1.19.8. What it still costs on the host is a full lookup per entry (2 syscalls, section 1).
- virtiofsd enables it unless `--no-readdirplus` or `--cache=never`.

### Writeback cache

- `FUSE_WRITEBACK_CACHE`: the guest buffers writes in the page cache, merges them, and trusts its own size and mtime. FLUSH on close must write dirty pages first (`file.c:457-458` shows `FOPEN_NOFLUSH` is ignored with writeback). Fewer WRITE requests for big files; for npm, one small write per file, so little change. [inferred]
- Risk (maintainer): data loss at VM shutdown unless every device is quiesced; stale if the host changes the file. libkrun config field exists (`passthrough.rs:579-592`) but no API sets it on 1.19.8 or main.
- Deferred guest writeback in slp's branch goes further (journal of namespace operations), see section 1.

### Multiple request queues

- Merged for virtiofs in Linux 6.10: commit 529395d2ae64 "virtio-fs: add multi-queue support" (2024-05-01). `virtio_fs.c` v6.9 has no `mq_map`; v6.10 has it. The device config `num_request_queues` can exceed 1; the guest builds `mq_map[cpu]` at probe from MSI-X affinities or `group_cpus_evenly()` (`linux:virtio_fs.c:870-892`) and each request goes to `fs->mq_map[raw_smp_processor_id()]` (`virtio_fs.c:1487`). Tug's 6.18 has it.
- libkrun advertises 1 request queue (`device.rs:77`) and one thread. virtiofsd also has `REQUEST_QUEUES = 1` (`virtiofsd/src/vhost_user.rs:40-47`).
- From Linux host numbers in issue 924, one request thread served 108,751 stat per second with 16 guest processes against 13,078 with one, so the worker is not saturated by stats; the limit is per-request latency. [inferred reading of those numbers] For Tug, 3.3k files per second on npm ci is far below what one thread can handle at the measured host syscall costs (section 5, about 90 microseconds per created file under `LinuxComplete`, so about 11k files per second). [inferred]

### Synchronous queues and spin wait (guest side latency)

- Sync queues: slp's `VIRTIO_FS_F_SYNC`, described above. The guest kernel branch is Linux 7.3-rc based. Documentation in https://github.com/slp/linux/blob/virtiofs-guest-cache/Documentation/filesystems/virtiofs.rst ("The device must complete requests on a synchronous queue and publish the used buffers before returning from a queue notification").
- Spin wait: ArcBox PR in section 3.

### FUSE passthrough

- Needs the server to register a backing file with an ioctl on `/dev/fuse` and the guest kernel to do the I/O on that file (`linux:inode.c:1422-1439` enables it from `FUSE_PASSTHROUGH` plus `max_stack_depth`). The backing file must be a file the guest can open, but the data is on the Mac. libkrun has no `FUSE_PASSTHROUGH` constant. Not applicable to host shared folders. [inferred]

### DAX

- Kernel: `-o dax=always|inode`, `FUSE_HAS_INODE_DAX`, window via the virtio shared memory region. It maps file pages into the guest, which avoids data copies and READ requests only. See the macOS failure above.

## 5. macOS side

### Path resolution for `/.vol`

- In XNU, a path starting `/.vol/` is a "legacy volfs style" path translated inside `namei`: it parses the volume id and file id, runs `VFS_VGET` for the vnode, `build_path()` to get the real path, appends the rest, and then walks that full path from the root. If the walk returns ENOENT it retries up to 5 times. The comment says "For compatibility reasons we currently allow these paths, but future versions of the OS may not support them." `xnu/bsd/vfs/vfs_lookup.c:373-447` (translation), `:706-745` (restarts), `:2312-2400` (`vfs_getrealpath`). Source: https://github.com/apple-oss-distributions/xnu (main). This is why `/.vol/<dev>/<ino>` stops working once a file is unlinked.
- `openbyid_np()` does the same: `fsgetpath_internal` then `openat_internal`, and it needs an entitlement. `xnu/bsd/vfs/vfs_syscalls.c:5451-5550`. There is no cheaper by-inode open in user space.
- [measured here] The extra cost of `/.vol` on a warm cache is small: `lstat` absolute path 0.68 microseconds, `lstat("/.vol/dev/ino")` 1.32, `lstat("/.vol/dev/dir/name")` 1.16, `fstatat(dirfd, name)` 0.57. Open plus close: 10.65 microseconds by absolute path, 11.47 by `/.vol`, 10.20 by `openat(dirfd)` (deep path 12 levels). A shallow directory gave the same picture. So a per-directory fd cache would save about 0.6 microseconds per call, not more.

### Measured costs of the calls libkrun makes [measured here]

Method: a C program (`<scratch>/mb/src/bench*.c`, built with `cc -O2`) ran on this Mac (Apple silicon, macOS 27.0.1, APFS, Spotlight indexing enabled on `/`, no Tug VM running) in a scratch directory under `/private/tmp`, 3,000 files, best of 5 repetitions, warm cache, single thread. Other work was running on the machine, so treat values as approximate. Files were removed afterwards.

| Call | Time |
|---|---|
| `lstat` (file) | 0.7 to 1.2 microseconds |
| `fstat` (open fd) | 0.2 |
| `getxattr` of a missing name | 7.9 to 8.8 |
| `getxattr` of an existing `user.containers.override_stat` | 7.8 to 8.0 |
| `fgetxattr` missing, on an open fd | 5.6 to 6.8 |
| `listxattr` (no attributes, or one) | 1.1 to 1.7 |
| `open(O_RDONLY)` | 8.0 (first pass 11.5) |
| `close` after read-only open | 0.3 to 0.5 |
| `open(O_CREAT\|O_EXCL)` new file | 28 to 34 |
| `fsetxattr` of the override attribute | 10 to 11 |
| `write` of 5 bytes to a new file | 8 to 9 |
| `close` of a file that was written | 4.3 to 4.5 |
| `unlink` | 26 to 27 |
| `dup` + `close` (what libkrun FLUSH does) | 0.17 |

Consequences, derived: [inferred]
- `getxattr` costs about 7 times a `lstat`, and libkrun does one per LOOKUP, GETATTR and READDIRPLUS entry. That matches PR 982's own numbers (`getxattr` 11 to 23 microseconds, `lstat` 2).
- A created file under `LinuxComplete` costs the host about 28 + 10 + (lstat 1 + getxattr 8) + 8 + 4 = about 60 microseconds, about 85 to 90 with the lookups and handle bookkeeping around it. Native creation of the same file does not pay the xattr (about 10) or the lookup (about 9). Against about 200 microseconds of extra time per file measured in Tug, the host syscalls are less than half; the rest is request count and request latency.

### Fast ways to stat and list many files

- `getattrlistbulk(2)` returns names and requested attributes for many directory entries in one call per buffer; entry order is unspecified; the first attributes must include `ATTR_CMN_NAME` and `ATTR_CMN_RETURNED_ATTRS`; do not mix with `readdir` on the same fd. https://keith.github.io/xcode-man-pages/getattrlistbulk.2.html . libkrun uses `fdopendir` and `readdir` plus a `lstat` and `getxattr` per entry. [no source states getattrlistbulk would be faster than that; it removes the per-entry `lstat` but not the xattr read]
- `open(2)` flags documented on macOS: `O_EVTONLY` ("only intended for monitoring a file for changes (e.g. kqueue)" and does not block unmount), `O_SYMLINK` (open the link itself), `O_NOFOLLOW_ANY`, `O_RESOLVE_BENEATH` (path may not escape the directory fd), `O_DIRECTORY`. There is no `O_PATH`. https://keith.github.io/xcode-man-pages/open.2.html
- `F_GETPATH` (fd to path) exists; no source read for cost.
- Per-directory fd cache plus `fstatat`/`openat`: measured above, about 0.6 microseconds saved per path call. Cost is host fd count: `kern.maxfilesperproc` is 92,160 on this Mac and `ulimit -n` 1,048,576 in this shell (checked with `sysctl`). A 63k-file `node_modules` has about 7.4k directories (libkrun PR 944 data). libkrun already hit EMFILE in two cases (issues 988, 539) and Apple's container did too (apple/container issue 1097).
- Extended attributes are expensive on APFS in general: `bsdtar` reads them per file, which is why the native `tar` column in `baseline.md` (15.9 s) is not comparable. PR 982 and the table above give numbers.

### Open and close cost on APFS

- [measured here] open about 8 microseconds, close of an unmodified file under 0.5, create about 30, unlink about 26 (table above).
- A clean source of per-call APFS cost against Linux: [not found]. Searches returned anecdotes (Rails boot reading small files slower on macOS, configure scripts slower, Apple engineer attributing part to sandbox and design differences).

### Spotlight, XProtect, antivirus

- Reports only, no controlled test: endpoint security software made `npm install` 3 to 5 times slower in a Jamf community thread; Spotlight indexing of `node_modules` and the `.metadata_never_index` marker (https://www.bram.us/2019/08/27/prevent-apple-spotlight-from-slowing-down-your-mac-by-preventing-it-to-index-node_modules-folders/); XProtect Remediator scans (https://eclecticlight.co/2025/01/03/why-xprotect-remediator-scans-now-take-longer/). Treat as unquantified.
- This applies to the host side of the share regardless of the server design. Tug's bench numbers were taken with Spotlight enabled on `/` (the same state I measured in). [inferred from `mdutil -s /` on this machine, not from the bench logs]

### Change notification: kqueue and FSEvents

- From the SDK header `FSEvents.h` (MacOSX27.0 SDK): FSEvents lets an application "monitor the whole file system hierarchy rooted at a specified directory (and still get precise per-directory notifications) -- to do this with the kqueues API would require the client to monitor each directory individually". A `latency` parameter delays and coalesces events: "Specifying a larger value may result in more effective temporal coalescing, resulting in fewer callbacks". `kFSEventStreamCreateFlagFileEvents` gives per-file events but "will generate significantly more events than without it". `kFSEventStreamEventFlagMustScanSubDirs` appears when events were coalesced hierarchically or dropped (`UserDropped`, `KernelDropped`). Header path: `/Library/Developer/CommandLineTools/SDKs/MacOSX27.0.sdk/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/FSEvents.framework/Versions/A/Headers/FSEvents.h`.
- kqueue needs one open fd per watched directory (and per file for file-level events), opened with `O_EVTONLY`; a `node_modules` tree needs thousands. FSEvents needs one stream. [inferred from the two documents above; no source gives a measured cost for a 44k-file tree]
- OrbStack's maintainer attributes odd events to macOS: "file modifications are occasionally being misreported as creations" (issue 235) and later "Fixed file watchers missing some changes from macOS" (v2.2.2).
- FSEvents does not deliver the close-write event; Docker forum answers said neither FSEvents nor kqueue can give `IN_CLOSE_WRITE`, and rename pairs are not given by FSEvents. (Search summary of old osxfs-era threads. [secondary source, not read directly])

### How others deliver host events to the guest

- OrbStack: real inotify and fanotify in the guest, driven from macOS events (issue 58). Mechanism not published.
- Lima and Colima: host FSEvents, guest agent touches the file (`chtimes`), no DELETE events (links in section 3).
- Docker Desktop: older osxfs mapped FSEvents to inotify inside its server; 4.33 notes "optimized host change notifications".
- Podman machine: none (issue 22343).
- libkrun: none (grep of `fuse.rs` and `server.rs` finds only poll notify definitions).

## 6. Published benchmarks

| Date | Source | Workload | Result |
|---|---|---|---|
| 2022-03-16 | Docker 4.6 blog | MySQL import 284 MB; `composer install`; TypeScript app boot | 3m16s to 18s; 1m27s to 11s; 1m30s to 18s (gRPC FUSE to VirtioFS preview) |
| 2022-03-19 | Jeff Geerling | Drupal install | 93.750 s gRPC FUSE; 25.461 s VirtioFS; 15.020 s on M1 Max |
| 2023-12-01/02 | ddev discussion 5599 | `./run.sh` big Drupal site (10 runs); `drush site:install` | Colima virtiofs 138.3 s, OrbStack virtiofs 99.0 s, either with Mutagen 62 s; 14.9 s vs 13.8 s |
| 2023-07-04 | OrbStack issue 204 | cached small file scan; rg on 1.6k npm packages | up to 21x faster cached, 1.3x uncached; 2.9x |
| 2024-05-22 | OrbStack blog | `pnpm install`, `yarn install`, `rm -rf node_modules`, 1614 packages | 12.2 vs 10.9 s native; 9.8 vs 7.9 s; 4.0 vs 3.6 s |
| 2025-09-23 | libkrun 414 / Podman PR 27059 | `podman build` of a 10 GB context | applehv 9.99 s, libkrun 12.62 s (not a bind mount workload) |
| 2026-04-29 | libkrun 655 | `make -j16` crun | 11.22 s libkrun virtiofs vs 6.05 s libvirt |
| 2026-07-31/08-01 | ArcBox `fs-perf-limits.md` | stat, negative lookup, create/delete, find, rm -rf on Apple virtiofs, Colima vs own guest kernel | numbers in section 3 |
| 2026-10-14 | libkrun 924 | 5000 files, stat, create, unlink, fio | numbers in section 1 |
| 2026-10-16 | libkrun 933 | libkrunfw build, fio, unlinkat | numbers in section 1 |
| 2026-10-24 | libkrun 943, 944, 945 | 63,224-file `node_modules`: unpack, `find`, `du`, `rm -rf` | unpack 36 s, find 1.4 s, du 1.3 s, rm -rf 8.6 s on Virtualization.framework; libkrun results in section 1 |
| 2026-11-18 | apple/container 2538 | `npm ci` 11,060 files, `git status` kubernetes | Apple container 4.31, 4.54, 6.46 s vs OrbStack 1.76, 1.92, 3.01 s; `git status` 899 ms vs 234 ms vs 143 ms native |
| Tug (this repo) | `bench/baseline.md`, `phase2.md` | `npm ci` 44,439 files | 13.62 s (6.89 OrbStack, 4.62 native) |

- [not found] published numbers for Rails boot or PHP/Composer comparing OrbStack, Colima and Apple's `container` side by side, other than the 2022 Docker figures above and the 2023 DDEV runs.
- A summary page "Docker on macOS is still slow" (2025-01-04, https://engineered.at/articles/docker-on-macos-is-still-slow) was only available as a secondary summary, which quotes bind mounts "about 3x slower than native, down from 5-6x two years earlier". [secondary, unverified]

## 7. virtiofsd (the Rust daemon) against libkrun

Source: https://gitlab.com/virtio-fs/virtiofsd at `v1.15.0-5-g71c210f` (2026-12-03).

Present in virtiofsd, absent from libkrun 1.19.8:
- Cache policies and timeouts as a user option: `--cache auto|always|metadata|never` with timeouts 1 s, 86400 s, 86400 s, 0 (`src/main.rs:726-731`). libkrun fixes 5 s and policy Auto; main adds setters.
- `--thread-pool-size` (default 0, off): request handling on a pool (`src/vhost_user.rs:126-135`, README line 232). libkrun has no pool.
- `--allow-mmap`, `--allow-direct-io`, `--no-readdirplus`, `--writeback`, `--killpriv-v2` (off by default), `--posix-acl`, `--xattrmap`, `--inode-file-handles` (default `prefer` since 2025-06, commit 964a865): inode references by file handle instead of an `O_PATH` fd. libkrun (macOS) uses `/.vol` paths; macOS has no equivalent of `open_by_handle_at` in user space.
- `set attr_timeout to zero for suid/sgid regular files` when killpriv-v2 is on (commit 94b175e, 2026-11-17). libkrun enables killpriv-v2 without that guard.
- `remove redundant inode lookups in open_inode()` (commit 2b7564c, 2026-05-15).
- Migration support, seccomp, sandboxing: not relevant to speed.

Missing from both:
- No-open (ENOSYS from open), `FOPEN_NOFLUSH`, a negative-entry reply for missing names, a notification queue (`vhost_user.rs:40-47`: "Since VIRTIO_FS_F_NOTIFICATION is not advertised we do not have a notification queue"), more than one request queue (`REQUEST_QUEUES = 1`), `CACHE_SYMLINKS`, and FUSE passthrough. virtiofsd's FLUSH is also `dup` + `close` (`src/passthrough/mod.rs:2316-2335`), the same code libkrun inherited.
- virtiofsd sets `max_pages` and `max_write` the same way (`src/server.rs:945-971`).

Present in libkrun, absent from virtiofsd: `AugmentFs` virtual files, the macOS `DirStream` preload, `LinuxSimplified` and fixed-owner semantics.

## Candidates ranked by expected gain

Ranking is by my estimate of gain on the `npm ci` and tree-walk workloads for the effort and risk, using only the evidence above. No gain is promised as a number; numbers quoted are from the cited sources on other setups.

1. Make each request cheaper to complete (guest wake path).
   - Removes: no round trips, but cuts the latency of every one of them. ArcBox's spin wait gave +58% stat, +40% negative lookup, +28% create/delete on Apple's virtiofs. Sync queues gave 38% faster `make` and unlink 161 to 103 microseconds on libkrun itself.
   - Where: guest kernel (`guest/kernel/patches/`, a patch like https://github.com/arcboxlabs/kernel/pull/17, in `request_wait_answer`) needs no libkrun change. The sync queue route needs the libkrun branch `virtiofs-negotiated-syncqueues` (`device.rs`, `worker.rs`, `mmio.rs`) and the matching kernel branch; both unmerged and experimental.
   - Consistency risk: none for data or metadata. Spin wait costs guest CPU (bounded 40 microseconds, skipped for READ and WRITE).
   - Sureness: high that the wake path is a large part of each round trip (1:1 IPI and IRQ evidence; maintainer reasoning in 933). Medium that the same gain carries over to libkrun's pipe-and-kqueue wake chain, which is slower than Apple's device. [inferred]

2. Remove the FLUSH round trip.
   - Removes: 1 synchronous request per close, per file. About 50,500 requests in the `tar` test (50,500 `close` calls in `bind_strace.txt`).
   - Where: either guest (`fc->no_flush = 1` for virtiofs, as OrbStack's kernel does) or server (`libkrun/src/devices/src/virtio/fs/server.rs:829` return ENOSYS once, or add `FOPEN_NOFLUSH` to `OpenOptions` in `fuse.rs:50-71` and set it in `macos/passthrough.rs:900-912`).
   - Consistency risk: none found. libkrun's flush does nothing useful (`dup` and `close`), and byte-range locks are not offered. Data reaches the host at WRITE time. With writeback cache on it would matter; it is off.
   - Sureness: high on the mechanism (kernel source read, OrbStack does it). The wall-time gain is unmeasured.

3. Cut host syscalls per request, mainly the `user.containers.override_stat` xattr.
   - Removes: no round trips; about 7 to 10 microseconds of host time per LOOKUP, GETATTR and READDIRPLUS entry, and about 10 microseconds per CREATE or MKDIR (`fsetxattr`). Measured here: `getxattr` 8 microseconds against `lstat` 1.
   - Where: `macos/passthrough.rs:230-258` (`get_xattr_lstat`, `get_xattr_fstat`): list names first (main commit 68b016e8, PR 982; `find` over 10,000 files 290-450 ms to 99-190 ms). A bigger step is `LinuxSimplifiedFixedOwner` (main commits f8162594 and 1019, no xattr at all and cacheable attributes), or caching the "no override" result per inode. Needs libkrun main or a backport.
   - Consistency risk: `listxattr` first has none. Fixed owner changes semantics: guest `chown` is accepted but not kept, setuid files appear owned by the fixed owner (documented in PR 945), device nodes and sockets still need the xattr (`mknod_complete`).
   - Sureness: high for the measured host costs; medium for the share of total time (my estimate: well under half of the 200 microseconds per file).

4. Cache negative lookups.
   - Removes: the repeat LOOKUP for every missing name (module resolution, autoload probes, `.gitignore` and config probes). For `npm ci`, the LOOKUP before each CREATE if the dentry is not already known.
   - Where: `server.rs:198-207` reply an entry with `nodeid = 0` and the entry timeout instead of an error when the host `lstat` fails with ENOENT (`macos/passthrough.rs:1426-1440`).
   - Consistency risk: a name the host creates stays "missing" in the guest for the entry timeout (5 s now). Same class as the 5 s staleness already documented in `phase2.md`. Guest-created names update the guest dentry directly.
   - Sureness: kernel behavior verified in source; no number for libkrun. ArcBox lists negative lookup as a distinct hot path.

5. Keep guest page cache across opens (`KEEP_CACHE`).
   - Removes: re-reading file data from the host after every open of an unchanged file (matters for `tsc`, test runners, repeated `tar`/`grep`). Not `npm ci` itself.
   - Where: `macos/passthrough.rs:900-912` and `1767-1771`. Cache policy `Always` exists but is unreachable in 1.19.8; main has `krun_fs_device_set_cache_policy`. A per-inode "mtime, ctime and size unchanged" check is PR 972 (Linux backend only).
   - Consistency risk: `Always`: host edits are not seen in cached data until the guest cache is dropped (needs invalidation). `KeepUnchanged`: stale only if a host process changes data without updating mtime (writable mmap).
   - Sureness: medium. Mechanism clear (issue 939), no macOS numbers.

6. Longer entry and attribute timeouts plus invalidation.
   - Removes: revalidation LOOKUP and GETATTR after expiry; matters for long-lived watchers and repeated tree walks. Attribute timeout 0 doubled Tug's times, so the timeout is load-bearing; moving 5 s up helps only repeated passes.
   - Where: `device.rs:79-92` and `macos/passthrough.rs:626-628` (main: `set_cache_timeouts`). Invalidation needs a channel the stock guest driver lacks (section 4): a notification queue patch in the guest kernel, plus FSEvents on the host.
   - Consistency risk: host edits stale up to the timeout; rename-over files ENOENT up to `entry_timeout` (issue 888); invalidation by FSEvents has coalescing and drop cases (`MustScanSubDirs`, `KernelDropped`).
   - Sureness: low to medium. Docker and OrbStack do this but publish no timeout values.

7. Deferred guest writeback for exclusive directories (slp's `virtiofs-guest-cache`).
   - Removes: most LOOKUP, GETATTR, CREATE, WRITE, SETATTR and RELEASE round trips for a directory only the guest touches (the maintainer's "drastically improves" feature).
   - Where: kernel branch `fs/fuse/defer.c`, libkrun `device.rs` (`set_deferred_writeback`). Not merged, no benchmarks, "end-to-end guest validation is pending".
   - Consistency risk: highest of all. "The guest must exclusively own the exported directory", no host edits seen, data lost on guest crash before a checkpoint. Only fits a dependency directory the Mac never touches.
   - Sureness: low on readiness; high on potential.

8. No-open for reads, with a fd cache per inode.
   - Removes: OPEN and RELEASE per file read, and OPENDIR and RELEASEDIR for directories (4 of every walk's requests).
   - Where: ENOSYS from `open` and `opendir` in `macos/passthrough.rs` plus a per-inode fd cache (main already shares one fd between read-only handles, PR 988); `readdir` needs its own stream state without a handle.
   - Consistency risk: none new, but host fd count grows and `O_TRUNC`, `O_APPEND` and write opens need care. Creates still send RELEASE.
   - Sureness: medium on request savings, low on net gain (host `open` is about 8 microseconds [measured here]).

9. `getattrlistbulk` for READDIRPLUS.
   - Removes: the per-entry `lstat`; not the xattr read unless combined with item 3.
   - Where: `macos/passthrough.rs:95-152` and `1589-1627`.
   - Consistency risk: none. Sureness: low; saves about 1 to 2 microseconds per entry out of about 12.

10. More request queues or a worker pool.
    - Maintainer says it barely helped; stat load already runs 8 times faster with parallel guest processes on one thread (issue 924); my estimate says the server is far from saturated for `npm ci`. Where: `device.rs:77`, `worker.rs`. Low expected gain, medium effort.

11. Dirfd-relative syscalls instead of `/.vol` paths.
    - Saves about 0.6 microseconds per call [measured here] and fixes the rename-over ENOENT in issue 888 only if inode identity moves to fds. High fd cost. Low gain for speed.

12. Not worth pursuing for this workload: DAX (data only, and broken on macOS until PR 1056), FUSE passthrough (inapplicable), writeback cache alone (one small write per file), CACHE_SYMLINKS (symlinks are few; low), moving to the libkrun main branch only for API reasons (needed for items 3, 5 and 6 as written, since 1.19.8 exposes none of these settings).

## Not found

- Any OrbStack statement of the actual caching and invalidation design, timeouts, or how it detects host changes (only logs, a stale 2023 kernel mirror and release notes).
- A kqueue versus FSEvents cost measurement for a 44k-file tree.
- A clean APFS versus Linux per-syscall comparison. (I measured APFS only.)
- Open libkrun or krunkit issues on a virtiofs notification queue or on `FUSE_NOTIFY_INVAL_*`.
- A Linux kernel series adding the virtiofs notification queue after 2021.
- Any benchmark of Rails boot or Composer across OrbStack, Colima and Apple `container` after 2023.
- How `strace -c` was run for `bench/results/phase2/bind_strace.txt` (see the caveat at the top).
- The cause of Tug's DAX EIO on libkrun 1.19.8 (unlogged); PR 1056 matches it but needs a log line to confirm.
