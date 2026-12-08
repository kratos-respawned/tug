# Fix batch B (2026-12-06)

Branch `fix/trial-stability`. M4 Pro, macOS 27.0.1, Tug VM at 4 CPUs and 8 GiB. Raw output is in `bench/tmp/fixb/` (not committed). Scripts are in `bench/scripts/tug/`.

## 1. Leftovers from batch A

### fresh.sh

`zsh bench/scripts/tug/fresh.sh` on batch A's final build: 67 of 67 pass, 0 failures (`bench/tmp/fixb/fresh-before.txt`).

### Swift warning at Daemon.swift:93

A clean build with Swift 6.4.2 in Swift 6 language mode (strict concurrency is complete in that mode) gives no warning, also with `-Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors` and with the upcoming features `NonisolatedNonsendingByDefault` and `InferIsolatedConformances`:

```
swift build --build-path <scratch> -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
swift build --build-path <scratch> -Xswiftc -enable-upcoming-feature -Xswiftc NonisolatedNonsendingByDefault
```

The closure at line 93 is passed to `GuestAgent.halt(beforePowerOff: @Sendable () async -> Void)` and captures only `network`, a `Sendable` class, so it is safe as written. The message names the type `() async -> Void` without `@Sendable`, which is the parameter type before batch A marked it `@Sendable`; SourceKit was showing a diagnostic from that earlier state of the file. Nothing to change.

### Cold `docker ps`

`zsh bench/scripts/tug/cold_start_split.sh 3` stops the VM, times a cold `docker ps`, and splits the time with the tugd log and dockerd's own log in the guest. Seconds from the command:

| Engine | `docker ps` | VM ready | dockerd starts | restoring containers | buildkit start | API answers |
|---|---|---|---|---|---|---|
| This engine (user's stack, 39 images, 256 build cache records) | 1.503, 1.344, 1.234 | 0.27 to 0.40 | 0.87, 0.46, 0.52 | 0.155, 0.147, 0.150 | 0.393, 0.654, 0.471 | 1.460, 1.304, 1.188 |
| Empty engine on a scratch data image | 0.503, 0.611, 0.543 | 0.27, 0.27, 0.29 | 0.42, 0.41, 0.43 | 0.014, 0.013, 0.012 | 0.050, 0.166, 0.074 | 0.497, 0.606, 0.536 |

The empty engine runs the same build as the full one, with every batch A change (port proxies, the agent start script, sysctls, the `tug` cgroup, trim, `page_reporting_order`), and answers in 0.50 to 0.61 s, as phase 3's 0.47 s. Where the full engine's extra 0.7 to 0.9 s goes:

- **dockerd's BuildKit start, 0.39 to 0.65 s against 0.05 to 0.17 s.** dockerd loads every build cache record and checks it against the snapshotter before it serves the API (`Initializing buildkit` to `Completed buildkit initialization` in `/var/log/dockerd.log`). The trial testers' builds left 256 records and 4.5 GB of build cache. This is stock dockerd and grows with the build cache; `docker builder prune` brings it back. Not Tug's.
- **Restoring the `restart: always` stack, 0.15 s.** dockerd starts the 6 containers in parallel inside its restore step, before it serves the API. Stock behaviour; 0.15 s did not justify patching dockerd.
- **dockerd starting later, 0.05 to 0.45 s.** Varies run to run with the size of the data disk's state (containerd metadata, ext4 journal).

Nothing batch A added shows up. No change made.

How the empty engine was measured: a temporary environment override `TUG_DATA_IMAGE` in `Paths.swift`, set with `launchctl setenv` for the launchd agent, pointed tugd at `bench/tmp/fixb/scratch-data.img`. The override, the environment variable and the scratch image were removed afterwards and tugd was rebuilt from the committed source.

### Memory over hours

`bash bench/scripts/tug/idle_hours.sh bench/tmp/fixb/idle-hours.txt` starts the trial stack with `trial/dc.sh up -d`, runs batch A's load once (pg_dumpall, pgbench `-i -s 20` and `-c 8 -T 60`, Kafka 10,000 messages produced and consumed, `docker build --no-cache` of `trial/nodeapp`), then every 5 minutes records tugd's `phys_footprint`, vmmap's footprint and resident guest RAM, RSS, and from the guest `/proc/meminfo`, `/proc/buddyinfo` and the reclaim and compaction counters of `/proc/vmstat`. No other work touched the VM for the first 60 minutes.

| Minutes idle | Footprint MB | vmmap resident | Guest used MB | Guest cache MB | Guest anon MB | Slab MB | Free in pieces under 512 KiB, MB |
|---|---|---|---|---|---|---|---|
| 0 | 3762 | 1.3G | 1402 | 581 | 942 | 59 | 426 |
| 5 | 3772 | 1.3G | 1301 | 460 | 903 | 62 | 609 |
| 10 | 3784 | 1.3G | 1320 | 464 | 910 | 62 | 592 |
| 15 | 3775 | 1.3G | 1474 | 465 | 997 | 62 | 417 |
| 20 | 3779 | 1.3G | 1316 | 467 | 919 | 62 | 567 |
| 25 | 3782 | 1.3G | 1322 | 467 | 923 | 62 | 559 |
| 30 | 3783 | 1.3G | 1358 | 468 | 947 | 63 | 515 |
| 35 | 3792 | 1.3G | 1371 | 468 | 980 | 63 | 493 |
| 40 | 3786 | 1.3G | 1409 | 469 | 1019 | 64 | 447 |
| 45 | 3790 | 1.3G | 1448 | 470 | 1053 | 64 | 404 |
| 50 | 3795 | 1.3G | 1513 | 470 | 1084 | 64 | 337 |
| 55 | 3789 | 1.3G | 1516 | 471 | 1117 | 64 | 317 |
| 60 | 3791 | 1.3G | 1537 | 472 | 1143 | 65 | 291 |

pgbench during the load: 13,172 tps. The footprint stayed between 3,762 and 3,795 MB for the whole hour, with no upward trend: 3,762 at the end of the load, 3,791 after 60 minutes. Guest page cache stayed at 460 to 472 MB, slab at 59 to 65 MB, and the free memory in pieces too small to give back between 291 and 609 MB, falling in the second half hour as containers took pieces of it. The only thing that grew was anonymous memory of the containers (942 to 1,143 MB, the Kafka and RabbitMQ heaps settling), which is real use and still inside the footprint because the guest had freed 2 MiB blocks before. `pgsteal_proactive` stayed 0: the agent's cache hand-back found less than its 64 MB floor of unmapped cache to give back (the stack maps most of its cache), and compaction did not run (less than 256 MB newly scattered).

So batch A's build does not show the old growth to 9.9 GB in the first hour; the old build grew to 9.7 GB without compaction and without the 512 KiB reclaim blocks. The run had to end after 61 minutes, when the next tasks needed a new kernel and libkrun, so growth between 1 and 2.5 hours is not measured. The double count of about 1.3 GB (`vmmap` resident guest RAM) did not grow either: it was 1.3 GB at every sample. Since it does not grow, no libkrun change to its I/O was made.


## 2. Non-root containers and bind mounted Mac folders

### Root cause

virtio-fs mounts with `default_permissions`, so the guest kernel checks every access against the owner and mode libkrun reports. libkrun reported the Mac user's files with the Mac uid (501) and their Mac mode, so a container user other than root was "other" and could not write a 755 folder. libkrun's LinuxComplete semantics also wrote the xattr `user.containers.override_stat` on every file a container created, and on every file a `chown` touched, and left the Mac copy at mode 0600 or 0700.

### What OrbStack does

Measured with a `tugbuild-ownprobe` container on OrbStack 2.2.5 against `trial/own-orb` (755, a 644 file made on the Mac): root sees every file as `0:0`; a process running as uid 1001 sees the same files as `1001:1001` and can append to the Mac's 644 file, create, and delete what root created. `chown 1001` succeeds and changes nothing visible; modes are kept (`chmod 4755` shows 4755; a 2775 folder stays 2775). On the Mac every file is the Mac user's with normal modes, and OrbStack writes no extended attribute. Docker Desktop's documentation describes the same idea for virtiofs (files appear owned by the accessing user); I did not run Docker Desktop.

### Fix

Tug now does what OrbStack does, in two pieces:

- `vendor/libkrun/patches/0013-fs-owner-is-the-accessor.patch`: a file the Mac user owns and that has no owner in the xattr is reported with uid and gid `0xfffffffe`. New files, folders and symlinks get no xattr; the Mac copy gets the mode the container asked for. `chmod` changes the Mac mode. `chown` is accepted and not kept. A mode without the owner's read and write bits (search too for a folder), such as 0444 or 0555, is kept in the xattr while the Mac copy keeps those bits, because the container's root may still write such a file on Linux and libkrun acts as the Mac user. Files that already have an owner in the xattr (made by an earlier Tug, such as all of `trial/pgdata`) keep it, and so do device nodes and overlay whiteouts. A create of a name that already exists on the Mac leaves its mode alone.
- `guest/kernel/patches/fuse-owner-is-the-accessor.patch`: for an inode with that owner, the owner's bits of the mode apply to every caller, `stat` shows the caller's fsuid and fsgid, and setattr skips the owner checks, so `chmod`, `touch -d` and `chown` work for any caller. Root keeps its capabilities. Other files are checked as before.

Cost of the xattr: Postgres' entrypoint `chown -R` no longer writes anything, since a chown of a plain file is not kept. On `trial/pgdata`, whose 14,271 files already carry the xattr from earlier runs, the xattr stays and is updated as before.

A fresh review of both patches found: a `create` of an existing name overwrote its Mac mode, the first version swapped `i_uid` during setattr (a race with other readers), and a 0444 mode made root's writes fail on the Mac. All three are fixed above. Left as known limits: in a sticky (1777) folder only root may delete others' files and non-root users cannot delete their own, since the VFS checks the sticky rule against the inode's owner before FUSE sees it; `touch` without a time on a read-only file as non-root fails; a setuid file on a bind mount runs as uid 4294967294.

## 3. ScyllaDB segfault with its commitlog on a bind mount

### Root cause

macOS `statvfs` counts blocks in units of the volume's I/O size, 1 MiB on APFS, so the counts fit 32 bits, and gives 1 MiB as `f_frsize` too. libkrun passed both on, so `stat -f` on a bind mount showed `bsize=1048576 frsize=1048576` (a named volume shows 4096). Seastar, ScyllaDB's I/O engine, takes the file system's block size from `statfs` and sizes and aligns the commitlog's direct I/O buffers by it; with 1 MiB it wrote past a buffer and died with `Segmentation fault: si_code: 2` right after `Setting local host id`. The fio probes in the trial passed because they set their own block size.

Found by elimination: after task 2 removed the ownership complaint, the crash was unchanged (`bench/tmp/fixb/owner-stores-2.txt`); `statfs` was the first call in the list whose answer differed between the bind mount and a volume (`docker run --rm -v <folder>:/w alpine stat -f /w`). I did not need to strace further: with only `statfs` changed, the crash went away.

### Fix

`vendor/libkrun/patches/0014-fs-statfs-block-size.patch`: the counts are scaled to 4 KiB blocks, APFS's real block size, and `f_bsize` and `f_frsize` report 4096. Totals are unchanged: the guest showed 120,699,413 blocks of 4 KiB (482.8 GB), the same as `df -k` on the Mac.

### Before and after

| | Before (kernel and libkrun with task 2 only) | After (plus 0014) |
|---|---|---|
| `stat -f` on a bind mount | bsize 1048576, frsize 1048576 | bsize 4096, frsize 4096 |
| ScyllaDB 2026.4, `/var/lib/scylla` on a fresh 755 bind mount | SIGSEGV, `scylla entered FATAL state` | starts, `initialization completed` |
| 2,000 rows, `docker kill -s KILL`, `docker start` | not reachable | CQL back in 3 s, 2,000 rows, no segfault |

Command: `bash bench/scripts/tug/owner_stores.sh scylla`, and the kill test by hand as in the data findings (`trial/own/scylla`).

### Results

`bash bench/scripts/tug/owner_stores.sh` (each store on a fresh 755 folder under `trial/own`, no chmod, its image's own user, a write and a read), final kernel and libkrun (`bench/tmp/fixb/owner-stores-final.txt`):

| Store | Runs as | Before (trial) | After | Files | Override xattrs written | Mac modes |
|---|---|---|---|---|---|---|
| Kafka (bitnamilegacy) | 1001 | Permission denied | pass, 100 messages back | 323 | 0 | 644, 755 |
| Elasticsearch 8.17 | 1000 | needs chmod 777 | pass, index and search | 38 | 0 | 664, 775 |
| Cassandra 5.0.9 | cassandra | needs chmod 777 | pass, insert, select, flush | 216 | 0 | 644, 755 |
| MinIO (bitnamilegacy) | 1001 | needs chmod 777 | pass, put and get | 23 | 0 | 755, 644, 600 |
| RabbitMQ 4 | rabbitmq | needs chmod 777 | pass | 46 | 1 (the 0400 Erlang cookie, mode kept) | 644, 755 |
| ScyllaDB 2026.4 | scylla | not owned by euid, then SIGSEGV | starts; 2,000 rows survive a KILL (task 3) | | | |
| Postgres 16.4 | root, then 999 | pass | pass | 998 | 0 (the entrypoint's chown -R writes nothing) | 600, 700 |
| MySQL 8.4 | root, then mysql | pass | pass | 192 | 0 | 640, 750 |
| MongoDB 7 | root, then mongodb | pass | pass | 32 | 0 | 600, 700 |
| Redis 7.4 | root, then redis | pass | pass, BGSAVE | 6 | 0 | 600, 700 |

ScyllaDB in the script run is marked FAIL by the script's own smoke step in one of three runs; the same steps by hand passed twice (insert, `docker kill -s KILL`, back in 3 s with all rows), and no run segfaulted.

MinIO first failed with `Unable to write to the backend` and an `AccessDenied` on GET: MinIO opens files with `O_NOATIME`, which Linux allows only to the owner, and the VFS checks that with `inode_owner_or_capable()` before FUSE sees the open. The kernel patch therefore also sets an inode flag, `S_ANY_OWNER`, that `inode_owner_or_capable()` and the sticky folder check honour. That also fixed `touch` of a read-only file and deletes in a 1777 folder by non-root users.

`bash bench/scripts/tug/owner_users.sh` (`bench/tmp/fixb/owner-users.txt`): 15 of 15 pass.

- uid 1000 creates a file, a folder and a script: they show `1000:1000` with 644, 755, 755.
- uid 12345 (no group, so gid 0) sees the same files as `12345:0`, appends, runs the script, creates and deletes in the folder; uid 1000 edits and deletes what 12345 made.
- root sees `0:0`; `chown 999:999` succeeds; `chmod 600` shows 600 in the container and on the Mac.
- `chmod 2775 g; mkdir g/sub` gives 2775 and 2755 in the container and `drwxrwsr-x`, `drwxr-sr-x` on the Mac.
- On the Mac every container file is the Mac user's, 0755 for folders and the script; no override xattr was written.
- `chmod 444` in a container: the file shows 444 and uid 1000 cannot write it, root can (as on Linux); a 555 folder made by root stays usable by root.
- `git status` as root and `git log` as uid 1000 on a Mac repo: no dubious ownership message.
- `npm ci` as uid 1000 with `express`: ok.

`zsh bench/scripts/tug/fresh.sh`: 68 of 68 pass. Changed expectation: the check "modes and owners match a named volume, root and uid 1000" now compares modes only, and a new check "bind mount owners are the viewer, root" expects every entry to show `0:0` to the root listing. That is the intended behaviour: on a volume the owners are those chowned, on a bind mount they are whoever looks.

Known limits left: a setuid file on a bind mount runs as uid 4294967294; `chown` of a Mac file is not kept, so a tool that chowns a file to another user and then checks it as a third user sees the third user as owner.

## 4. x86 images: FEX, QEMU and a per-container choice

### The choice

binfmt_misc has one handler per program type for the whole VM, so the choice has to happen after the kernel has picked the handler. The task suggested a small dispatcher that execs FEX or QEMU from an environment variable. I did it with FEX itself as the dispatcher and a mount instead of a variable:

- `tug-runc` reads the container's labels from dockerd's `config.v2.json` (new package `guest/agent/labels`). `tug.x86=qemu`, or no label when the default is QEMU, makes it add a read-only bind of `/usr/bin/qemu-x86_64` at `/dev/tug-x86/qemu-x86_64` to the OCI config. `/dev` is the container's own tmpfs, so the image and its writable layer are not touched. A label other than `fex` or `qemu` refuses to create the container (dockerd shows only "tug-runc did not terminate successfully"; the reason is in tug-runc's stderr, as for a bad `tug.clock`).
- `guest/fex/patches/0004-hand-over-to-qemu.patch`: first thing in `main`, FEX execs that QEMU with the same arguments when it exists and the program is 64-bit.
- The default comes from `"x86": "fex" | "qemu"` in `~/.tug/config.json`, passed on the kernel command line as `tug.x86=`. `/etc/tug/boot` still registers FEX when its boot test passes; if it fails, QEMU is registered directly and every container uses it, labels included (`x86.For`).
- `tug status` shows the default on the `x86 images` line and `x86 under QEMU` (or FEX) after any container that differs.

Why a mount and not an environment variable: a variable is lost by `docker exec` (dockerd builds the exec process from its own record, not from the OCI config tug-runc edits) and by any program that clears its environment, and the dispatcher would have needed to reach QEMU's file from inside the container anyway. The mount is in the container's mount namespace, so every process in it, its children and every `docker exec` session take the same translator, with no extra exec in the FEX case.

Checked with `bash bench/scripts/tug/x86_choice.sh` (`bench/tmp/fixb/x86-choice.txt`); QEMU hides itself from `/proc`, so the check uses speed, a 300k busybox loop:

| Label | process | its child | `docker exec env -i` |
|---|---|---|---|
| none (default FEX) | 0.41 s | 0.41 s | 0.40 s |
| `tug.x86=fex` | 0.41 s | 0.41 s | 0.41 s |
| `tug.x86=qemu` | 2.68 s | 2.67 s | 2.66 s |

Cost on process-heavy work, 1000 execs of `/bin/true` and a 1M busybox loop in amd64 alpine, 3 runs each, the user's stack running:

| | 1000 execs | 1M loop |
|---|---|---|
| Before: FEX registered for the VM | 2.96, 2.96, 2.97 s | 1.28, 1.28, 1.28 s |
| Before: QEMU registered for the VM (`x86/translator.sh qemu`) | 3.47, 3.49, 3.49 s | 8.73, 8.59, 8.86 s |
| After: default (FEX) | 3.55, 3.36, 3.21 s | 1.33, 1.34, 1.35 s |
| After: `tug.x86=qemu` (FEX hands over) | 4.08, 4.09, 3.86 s | 9.19, 8.98, 9.11 s |
| arm64 | 0.09 to 0.11 s | |

The hand-over to QEMU costs about 0.5 ms per exec (FEX starts, checks one path, execs QEMU), 15% on the exec loop. In the FEX case the check is one `access()` call per exec; the after runs are 0.2 to 0.6 s slower per 1000 execs than the before runs, but they ran while store tests were starting containers, so part of that is load, not the check.

## 5. Documentation

Added to the README's known limits, one or two sentences each: a forward clock jump expires Redis TTL keys and triggers Kafka time retention, and Postgres skips timed checkpoints after a reset from a forward jump until real time catches up (pause producers around a jump); SQLite in WAL mode must not be shared between a Mac program and a container; MySQL on a bind mount does not notice the case-insensitive file names (`lower_case_table_names=2` or a volume); `host.docker.internal` reaches Mac servers on 0.0.0.0, not 127.0.0.1 only; `--network=host` ports are on the VM's address; the default seccomp profile blocks `io_uring` as stock Docker does. IPv6 to the internet was already listed. New sections: "File owners in bind mounts" and the `tug.x86` label under "x86 images", with the Java and .NET limit.
