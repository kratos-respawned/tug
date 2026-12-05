# Tug phase 2: libkrun risks and per container clock

- Date: 2026-12-04, about 17:10 to 18:00 UTC. Same Mac: M4 Pro, 24 GB, macOS 27.0.1, mains power.
- Back end: libkrun 1.19.8 (`tugkrun`), 4 vCPUs, 8 GiB. OrbStack kept running the user's stack beside it.
- Raw output is in `results/phase2/`.

## Part 1: open risks of the libkrun back end

### Network

Method as in baseline.md: a Python socket client sends 4 GiB into a busybox `nc -l` sink through a published port, and `ab -n 1000 -c 1` against nginx:alpine. Download is `linux-6.18.66.tar.xz` (155.5 MB) from cdn.kernel.org with curl, in a container and on the Mac.

| Path | Mac to container | `ab -c 1` per request | `ab -c 16` |
|---|---|---|---|
| OrbStack (baseline) | 26.2 Gbit/s | 0.278 ms | 6813 req/s |
| gvproxy, forward on 127.0.0.1 through its API | 1.75 Gbit/s (1.74 to 1.76) | 0.251 ms (0.251 to 0.262) | 14860 req/s (14135 to 14900) |
| tugvmnet, to the VM IP | 13.74 Gbit/s (13.74 to 13.93) | 0.202 ms (0.202 to 0.206) | see caveat |
| tugvmnet, through tugforward on 127.0.0.1 | 13.74 Gbit/s (13.71 to 13.83) | 0.298 ms (0.290 to 0.298) | see caveat |

Download, bytes/s: Mac 12.8 to 17.7 MB/s, container on vmnet 5.6 to 21.0 MB/s, container on gvproxy 11.8 to 18.5 MB/s. The internet link is the limit for all three and varies run to run. Neither back end is slower than the Mac in a way these runs can show.

What was tried:
- gvproxy is 15 times slower than OrbStack for bulk transfer. Latency is fine.
- `tugvmnet` (`Sources/tugvmnet/main.c`, 104 lines) uses the macOS 26 vmnet network API (`vmnet_network_create`, `vmnet_interface_start_with_network`) in shared (NAT) mode with TSO and checksum offload. It needs no root. It does need the `com.apple.security.virtualization` entitlement: unsigned, `vmnet_network_create` fails with status 1002; ad-hoc signed with the entitlement it works. It moves Ethernet frames between vmnet and libkrun's unixgram backend (`krun_add_net_unixgram`, the same call gvproxy uses). The VM gets 192.168.65.2 by vmnet's DHCP, the Mac reaches it directly, internet works.
- `tugforward` (`Sources/tugforward/main.c`, 91 lines) listens on 127.0.0.1:port and relays to the VM IP, one thread pair per connection. It keeps the full 13.7 Gbit/s and adds about 0.09 ms per request.
- vmnet's own port forwarding rules apply to the external interface, not localhost, so they do not replace the forwarder.

Recommendation: switch to tugvmnet plus a localhost forwarder. It is 8 times faster than gvproxy, needs no root and drops gvproxy. Published ports on localhost: for the spike, `tugforward <vm ip> <port>...` by hand. Phase 3 should open and close the listeners from docker events (or move the forwarder into tugkrun).

Caveat: without keep-alive, `ab -n 10000 -c 16` failed after about 4355 new connections with "Connection reset by peer", both through the forwarder and straight to the VM IP. With keep-alive (`ab -k`) it ran 10000 requests at 54315 req/s, and 3000 new connections ran at 23182 req/s. So fast connection churn hits something after about 4000 connections (likely a port reuse clash with guest TIME_WAIT or vmnet's NAT table). Not investigated further. gvproxy did not show it.

### Bind mounts

libkrun's virtiofs server on macOS has fixed settings: entry and attribute timeout 5 s, cache policy "auto" (close to open), no writeback. None of these are reachable through the C API. The guest's virtiofs mount takes no cache or timeout options; the server sends the timeouts. What could be tried without rewriting:

| Setting | `npm ci` large | `find` | `tar` |
|---|---|---|---|
| OrbStack (baseline) | 6.89 s | 0.281 s | 1.67 s |
| Default (phase 1) | 14.37 s | 1.65 s | 9.24 s |
| Default, rerun now | 13.62 s (13.61 to 13.96) | 1.81 s (1.66 to 1.83) | 10.85 s (10.71 to 11.17) |
| Guest readahead 4096 KiB on the virtiofs bdi | 13.45 and 14.71 s | 1.66 and 1.78 s | 9.13 and 9.14 s |
| `KRUN_SEMANTICS_LINUX_SIMPLIFIED` (attribute timeout 0) | 26.96 s (26.42 to 27.47) | 2.21 s | 18.49 s |
| DAX window 4 GiB (`krun_add_virtiofs2`) and `-o dax=always` | every read fails with EIO | | |

- Nothing cheap helps. Readahead takes about 15% off `tar` and nothing off `npm ci`. Simplified semantics doubles every time because attributes are no longer cached. DAX mounts, but reading any file returns an I/O error, so it is not usable on macOS in this version.
- Where the time goes: `strace -c` (`results/phase2/bind_strace.txt`) shows `tar` making 50500 `openat` and 50500 `close` calls at 8 to 10 µs each, plus 44344 `sendfile` and 50568 `newfstatat`. Every open and close is a round trip to the host (FUSE open, flush, release), and libkrun's virtiofs device has one request queue. Per file round trips are the cost, not bandwidth. Real gains need server side work: more request queues, longer cache timeouts with invalidation, or OrbStack style caching. That is a rewrite, not a setting.
- Freshness with the default setting (`results/phase2/bind_edit_visibility.txt`): a container that reads the file every 10 ms saw each Mac edit within 1 to 9 ms. A container that polls `stat` saw the size change only when its cached attributes expired, up to 5 s later (2.0 s in a 3 s edit cycle). So file content is fresh, metadata can be up to 5 s stale. Tools that watch by polling mtime (nodemon `--legacy-watch`, webpack polling) will lag up to 5 s. Getting this under 1 s needs a libkrun change (the 5 s is hard coded in `src/devices/src/virtio/fs/device.rs`).

Recommendation: keep the default. Note the 5 s metadata lag, and plan a small libkrun patch for a 1 s attribute timeout when the file sharing work starts.

### x86 images

libkrun 1.19.8 has no Rosetta support: the source has no mention of Rosetta at all (`grep -ri rosetta` over the 1.19.8 tarball finds nothing), and Rosetta for Linux is only offered through Virtualization.framework's `VZLinuxRosettaDirectoryShare`, which Hypervisor.framework does not have. So QEMU user emulation through binfmt_misc is wired instead:
- `guest/rootfs/build.sh` copies the static `qemu-x86_64` out of `tonistiigi/binfmt` (pinned by digest) into the rootfs.
- `/etc/tug/boot` mounts binfmt_misc and registers it with flags `FCP`, so it works inside any container.

| Test (`results/phase2/x86_qemu.txt`) | arm64 | amd64 under QEMU |
|---|---|---|
| `docker run --rm --platform linux/<arch> alpine uname -m`, 6 runs | 0.30 s (0.27 to 0.39) | 0.31 s (0.29 to 0.35) |
| `dd 300 MiB | sha256sum`, 3 runs | 0.87 s | 3.26 s (3.22 to 3.29), 3.8 times slower |
| busybox shell loop, 1 million iterations, 3 runs | 0.85 s | 8.69 s (8.61 to 8.77), 10 times slower |

Recommendation: ship QEMU binfmt now. Revisit only if x86 images matter enough to justify a Virtualization.framework side VM for them.

## Part 2: per container clock

### Design check

The design holds, with two changes found while reading the 6.18.66 code:
- A time namespace's vvar page is a shared page that every task in the namespace maps. The vDSO already adds `offset[clock]` for every clock in the time namespace slow path (`lib/vdso/gettimeofday.c`, `do_hres_timens` and `do_coarse_timens`). Filling `offset[CLOCK_REALTIME]`, `offset[CLOCK_REALTIME_COARSE]` and `offset[CLOCK_TAI]` covers `clock_gettime` and `gettimeofday` in the vDSO with no vDSO code change. arm64 has no vDSO `time()`; musl and glibc implement it with `clock_gettime`. Unshifted containers never enter that path, so their cost cannot change.
- The vDSO reads the offset without a sequence count, so changing seconds and nanoseconds while tasks run could give a torn read. The realtime offset is therefore whole seconds only (nanoseconds must be 0, else EINVAL). One 64 bit word then changes atomically. This is the only restriction it adds.
- Absolute realtime waits go further than the timers listed in the brief. `pthread_cond_timedwait`, `sem_timedwait` and PI mutexes use futex with an absolute realtime deadline, and POSIX message queues use one too. Without converting those, a container shifted a year ahead waits a year. The patch converts them as well.

### Kernel patch

`guest/kernel/patches/timens-realtime.patch`, applied by `guest/kernel/build.sh` (it reverts the previous set and applies the new one when `patches/` changes). 11 files, 109 lines added, 23 removed:

| File | Change |
|---|---|
| include/linux/time_namespace.h | `realtime` (whole seconds) in `struct timens_offsets`, `timens_add_realtime()`, `timens_may_set_realtime()` |
| kernel/time/namespace.c | realtime in `do_timens_ktime_to_host` (REALTIME, REALTIME_ALARM, TAI), in `/proc/<pid>/timens_offsets` show and set; the realtime offset may be written after tasks joined; the root namespace is refused |
| kernel/time/namespace_vdso.c, namespace_internal.h | realtime, realtime coarse and TAI in the namespace vvar page, and an update of that page when the offset changes later |
| kernel/time/posix-timers.c | syscall `clock_gettime` for REALTIME, REALTIME_COARSE, TAI; absolute `clock_nanosleep` on REALTIME and TAI (`timer_settime` already converts through `timens_ktime_to_host`) |
| kernel/time/time.c | `gettimeofday` syscall; `settimeofday` and `clock_settime(CLOCK_REALTIME)` fail with EPERM inside a time namespace |
| kernel/time/timekeeping.c | `adjtimex` with modes fails with EPERM inside a time namespace |
| kernel/time/alarmtimer.c | `clock_gettime(CLOCK_REALTIME_ALARM)` |
| fs/timerfd.c | none needed, it already converts absolute times by clock id |
| kernel/futex/syscalls.c | absolute realtime futex deadlines |
| ipc/mqueue.c | `mq_timedsend` and `mq_timedreceive` deadlines |
| fs/proc/base.c | accepts `realtime` (or `0`) in `/proc/<pid>/timens_offsets` |

`clock_settime` inside a shifted container fails cleanly with EPERM, even with `CAP_SYS_TIME`. The VM clock is shared, so no container may move it from a shifted namespace, and an NTP client there would compute a wrong correction. A privileged process can still change its own namespace's clock with `echo "realtime <seconds> 0" > /proc/self/timens_offsets`.

### How the user sets it

- `docker run --label tug.clock=2026-01-01T09:00:00 ...` (absolute, UTC unless a zone is given: the container starts at that time and runs forward), or `tug.clock=-30d`, `+2h`, `+90m`, `+45s`. Compose: `labels: { tug.clock: "-30d" }`. No label means the VM clock and no time namespace at all.
- Labels do not reach the OCI `config.json` (checked: `--annotation` does, `--label` does not). `tug-runc` reads the label from `/var/lib/docker/containers/<id>/config.v2.json`, which dockerd writes before it calls the runtime. The id is the bundle directory name. This keeps the label, which works in `docker run` and compose and shows in `docker ps --filter label=...`. An annotation would work too, but is less familiar and not filterable.
- `tug-runc` (`guest/tug-runc/`, 175 lines of Go, static, built by `guest/tug-runc/build.sh`) is dockerd's default runtime through `/etc/docker/daemon.json`. On `create` or `run` with the label it adds `{"type":"time"}` to `linux.namespaces` and `linux.timeOffsets: {"realtime": {"secs": N}}` to `config.json`, then execs `/usr/bin/runc`. runc 1.6.0 passes the `realtime` key through to `/proc/<pid>/timens_offsets` unchanged.
- Change running containers: `bench/scripts/tug/clock.sh <container>... <time>` or `bench/scripts/tug/clock.sh --project <compose project> <time>`. It starts one privileged helper container that runs `tug-runc clock <time> <pid>...`, which computes one offset and writes it to every container's `/proc/<pid>/timens_offsets` in a loop. The values are identical whole seconds, so containers of a project agree exactly.
- `docker exec` joins the container's time namespace (runc does this already), so it sees the shifted time.

### Results (`results/phase2/clock_tests.txt`, `scripts/tug/clock_tests.sh`)

| Test | Result |
|---|---|
| Unlabelled container shows VM time (alpine, debian, static Go, node, python, Java 21, postgres) | Pass. All showed 2026-12-04T17:55:4x, same as the VM |
| `tug.clock=-30d` | Pass. All 7 showed 2026-11-04T17:55:4x; postgres `select now()` 2026-11-04 17:55:56 |
| `tug.clock=+365d` | Pass. All showed 2027-12-04T17:55:4x |
| `tug.clock=2026-01-01T09:00:00` | Pass. All showed 2026-01-01T09:00:00 to 09:00:01 (each container started about 0.3 s after the last) |
| Runs at normal speed | Pass. Two reads 5 s apart in a -30d container: 5.004 s realtime, 5 s uptime |
| `sleep 2` and absolute realtime deadlines 1 s ahead, at +0s, -30d, +365d | Pass. `sleep 2` took 2.00 to 2.01 s. `clock_nanosleep` TIMER_ABSTIME, timerfd TFD_TIMER_ABSTIME, `timer_settime` TIMER_ABSTIME, `pthread_cond_timedwait`, `sem_timedwait`, `mq_timedreceive` each took 1.000 to 1.005 s |
| `docker exec` | Pass. VM 2026-12-04T17:56:26Z, exec 2026-11-04T17:56:26Z |
| Change a running container | Pass. A loop printing `date` every second went from 2026-11-04T17:56:29Z to 2027-12-04T17:56:30Z. An exec session started before the change went from 2026-11-04T17:56:34Z to 2026-01-01T09:00:01Z |
| Compose project, two services on -30d | Pass. Reading A, B, A in quick succession from one process that switches namespaces: B minus mean(A) 0.001 ms in 3 of 3 reads |
| Token check (issued in one, 5 s expiry, checked in the other) | Pass: valid. Verifier read 0.077 s after issue |
| `clock.sh --project tugbench-clock +365d` | Pass. Both services moved, still 0.001 to 0.002 ms apart, token check valid |
| Past and future | Pass (-30d and +365d above) |
| `clock_settime` in a shifted container with `CAP_SYS_TIME` | EPERM, as designed |

Cost: 10 million `clock_gettime(CLOCK_REALTIME)` in a static musl binary (`results/phase2/clock_cost.txt`), 3 runs each:

| Kernel and container | ns per call |
|---|---|
| Unpatched kernel, unlabelled | 13.05, 13.06, 13.16 |
| Patched kernel, unlabelled | 12.28, 12.40, 12.56 |
| Patched kernel, `tug.clock=-30d` | 12.13, 12.26, 12.56 |

The unshifted path is not slower. Its vDSO code is unchanged, the difference is run to run noise. The shifted path costs the same within noise.

No regression on the patched kernel (same rootfs with tug-runc as default runtime):

| Test | Phase 1 | Unpatched now | Patched now |
|---|---|---|---|
| `docker run --rm alpine true`, 10 runs | 306 ms (232 to 364) | 287 ms (261 to 397) | 323 ms (269 to 393) |
| Same with `tug.clock=-30d` | | | 332 ms (246 to 414) |
| pgbench TPS, 3 runs | 17550 | 18385 (17638 to 18443) | 16309 (16290 to 17886), repeat 18251 (18038 to 18394) |

The first patched pgbench run was low. A repeat right after a fresh boot matched the unpatched kernel, so it was noise. The patch touches no code pgbench uses except a READ_ONCE in the realtime syscall path.

### What does not follow the shifted clock

Measured:
- File timestamps. A file touched in a -30d container got mtime 2026-12-04 (VM time) while `date` said 2026-11-04. In a container shifted into the past, new files look like they come from the future: `make` warns about clock skew and `tar` about future timestamps.
- `btime` in `/proc/stat` stays VM time, so `ps` and `top` start times look wrong by the offset.

From reading the code, not tested:
- Kernel log timestamps (`dmesg -T`), audit records, socket timestamps (`SO_TIMESTAMP`, `SIOCGSTAMP`), SysV IPC times (`msgctl`, `semctl`, `shmctl`), `adjtimex` and `ntp_gettime` reads, io_uring absolute realtime timeouts.
- A timer or wait armed with an absolute realtime deadline before the clock is changed keeps its old wake up instant. Waits started after the change are right. `TFD_TIMER_CANCEL_ON_SET` timerfds are not cancelled by a namespace offset change.
- A time namespace created inside a shifted container copies the offset at that moment and does not follow later changes.
- TLS: a container shifted far enough fails certificate checks against real services.
- The label is read again on every start: `docker restart` resets a clock changed with `clock.sh` back to the label, and an absolute label restarts at that time.
- Only containers created with a `tug.clock` label can be changed later. Use `tug.clock=+0s` for "VM time now, changeable later". Unlabelled containers stay out of time namespaces on purpose, to keep their path unchanged.
- The patch covers arm64 64 bit only. `sys_time` and the x86 vDSO `time()` are not converted, and the `CONFIG_POSIX_TIMERS=n` stubs and 32 bit compat `gettimeofday` are not either. Our kernel has none of these.

## Things found along the way

- `docker run -i` or `docker exec -i` with piped stdin never finishes on the libkrun back end. tugkrun's relay does not pass the client's half close to the guest (a phase 1 workaround), so the container never sees end of input. Seen with `dd ... | docker exec -i c cat` and `docker cp - | docker run -i ... tar x`. Needs a fix in phase 3.
- A bad binfmt_misc registration matches every native binary and makes the VM unable to start any process until reboot. The registration in `/etc/tug/boot` was checked to match only x86_64 ELF files.
- The tonistiigi/binfmt installer reports success but its registration does not reach the VM's binfmt_misc, so registration happens in the boot script instead.
- gvproxy hands the VM 192.168.127.3, not .2. `scripts/tug/ports.sh` uses .3.

## Exact commands

```
guest/kernel/build.sh                      # applies guest/kernel/patches/*.patch
guest/tug-runc/build.sh
guest/rootfs/build.sh                      # adds tug-runc, daemon.json, qemu-x86_64
./build.sh                                 # tugd, tugkrun, tugvmnet, tugforward
bench/scripts/tug/clock/build.sh           # clocktest and now-go into bench/tmp/clock
cd bench
scripts/tug/start-krun.sh --kernel $PWD/../build/guest/Image            # gvproxy
NETWORK=vmnet scripts/tug/start-krun.sh --kernel $PWD/../build/guest/Image
../build/bin/tugforward 192.168.65.2 58080 55201                       # localhost ports on vmnet
scripts/tug/ports.sh expose 58080 55201                                  # localhost ports on gvproxy
scripts/tug/bind_only.sh 3
scripts/tug/clock_tests.sh
scripts/tug/clock.sh --project <name> -30d
scripts/03_latency.sh 10; scripts/07_postgres.sh 3
scripts/tug/stop-krun.sh
```

`build/guest/Image-unpatched` is the phase 1 kernel, kept for the cost comparison.

## Caveats

- The network numbers are 3 runs each, with the user's OrbStack stack running beside.
- The DAX failure was not debugged. libkrun logs nothing without a log level set, so the cause is unknown.
- The amd64 CPU test emulates `dd` as well as `sha256sum`, so it measures QEMU on mixed work, not one kernel.
- The compose agreement test reads both namespaces from one process, so it measures clock agreement, not scheduling between containers.
- Absolute labels are interpreted at container create, rounded to whole seconds.
