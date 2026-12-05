# Phase 5: file events from the Mac, fast x86 images, leftover vmenet interfaces

Measured on 2026-12-05, M4 Pro, macOS 27.0.1, Tug with 4 CPUs and 8 GiB. Raw output is in `bench/results/phase5/`. The user's six work containers on OrbStack stayed stopped the whole time.

## 1. File events from the Mac

### How it works

1. The guest agent tells `tugd` which Mac folders running containers bind mount. It reads them from Docker after every container start and stop.
2. `tugd` watches those folders with one FSEvents stream. A folder inside another watched folder, or mounted twice, shares the outer watch. A single file mount watches its folder but forwards only that file.
3. FSEvents is created with `IgnoreSelf`. libkrun runs inside `tugd`, so every change the guest makes through virtiofs is hidden from the stream. A container's own writes never come back, and nothing the guest does in reply can loop.
4. `tugd` sends the changed paths in batches of at most one FSEvents callback (30 ms latency) over the agent's vsock channel. Renames are paired by file ID.
5. The agent passes each path to a new ioctl on the virtiofs mount, `FUSE_IOC_HOST_CHANGE` (`guest/kernel/patches/fuse-report-host-changes.patch`). It runs in two steps for a whole batch:
   - snapshot: record what the guest has cached for the path (inode, size, times, mode, owner), drop the cached name and attributes, and drop the page cache of a changed file. No events yet.
   - report: look the path up again on the Mac and compare. Then raise the event Linux would raise, through the kernel's own fsnotify calls.
6. The report step runs only if some inotify or fanotify watch exists in the guest. Without one, the snapshot step alone keeps the cache right.

Why this design: FSEvents flags pile up over a file's life (a chmod still shows `Created|Modified`), so they only say which paths to look at. Comparing the guest's cached state with a fresh lookup tells create, change, delete and attribute change apart the way Linux sees them. Raising events in the kernel makes them real inotify events: `inotifywait`, `fs.watch`, chokidar, nodemon, tsc and Vite need no change. Nothing writes to the Mac, so content, mode and mtime cannot change.

### Events delivered, against native Linux

| Change on the Mac | Event in the container | Native Linux for the same change |
|---|---|---|
| New file | `IN_CREATE`, `IN_MODIFY` if not empty, `IN_CLOSE_WRITE` | also `IN_OPEN`, one `IN_MODIFY` per write |
| Edit in place | `IN_MODIFY`, `IN_CLOSE_WRITE` | also `IN_OPEN`, one `IN_MODIFY` per write |
| chmod, touch | `IN_ATTRIB` | same |
| Rename | `IN_MOVED_FROM` and `IN_MOVED_TO` with one cookie | same |
| Save by rename (editor) | `IN_MOVED_FROM` of the temporary name, `IN_MOVED_TO` of the file | same |
| Delete | `IN_DELETE` on the folder, `IN_DELETE_SELF` on the file's own watch | same |
| New folder | `IN_CREATE` with `IN_ISDIR` | same |

- Reads on the Mac give no `IN_ACCESS`, `IN_OPEN` or `IN_CLOSE_NOWRITE`, because FSEvents does not report reads.
- macOS merges changes to one file within its 30 ms latency, so two quick writes give one `IN_MODIFY`.
- A rename between a watched folder and an unwatched one shows as a delete or a create, as on Linux across mounts.

### Results (`bench/scripts/tug/watch.sh 20`, output in `11_watch.txt`)

The watchers run in one container on a bind mount of `bench/tmp/watch/tree`: `inotifywait -m -r`, `fs.watch` recursive and non-recursive, chokidar 3 and nodemon 3. The Mac makes six kinds of change, 20 rounds each. Latency is measured on the Mac's clock, from the change to the line the watcher writes.

| Change, ms median / worst | inotifywait | fs.watch recursive | fs.watch flat | chokidar | nodemon |
|---|---|---|---|---|---|
| Create | 15 / 20 | 16 / 22 | 16 / 22 | 19 / 23 | 30 / 37 |
| Edit in place | 13 / 26 | 13 / 26 | 13 / 27 | 14 / 27 | 25 / 32 |
| Save by rename | 14 / 17 | 14 / 18 | 14 / 18 | 14 / 18 | 26 / 32 |
| Rename | 14 / 17 | 14 / 17 | 14 / 18 | 16 / 20 | 29 / 33 |
| Delete | 14 / 17 | 14 / 17 | 14 / 18 | 118 / 124 | 130 / 143 |
| New folder with a file | 15 / 26 | 6 / 16 | 5 / 17 | 10 / 22 | 21 / 32 |

- All inotify, fs.watch and chokidar events: median 15 ms, worst 124 ms over 480 events. The target was under 200 ms.
- chokidar and nodemon wait about 100 ms after a delete before they report it (chokidar's `atomic` option). nodemon adds its own debounce.
- After a watcher is told of a new folder, the agent waits 10 ms (at most 10 times a batch) before it reports the files inside, so `inotifywait -r` can add its watch first. A program on Linux gives it that time by doing the mkdir before it writes inside.

| Test | Result |
|---|---|
| Every change seen by every watcher within 3 s (120 changes x 5 watchers) | PASS |
| Express under nodemon, edit on the Mac to new response, 10 saves | PASS, median 0.088 s, worst 0.105 s |
| `tsc --watch`, edit on the Mac to new `dist/index.js`, 10 saves | PASS, median 0.284 s, worst 0.294 s |
| `git checkout` of 1100 files, 3 times: content right in the container | PASS, 0.13 to 0.18 s after git started |
| Same: chokidar got every changed file | PASS, 0 of 1100 missing, 3 of 3 |
| Same: inotifywait got every file or its new or removed folder | PASS, 0 of 1100 missing, 3 of 3 |
| A container's own events equal a named volume's | PASS, 29 and 29 |
| Mac files untouched (sha256, mode, mtime) | PASS |

- Dev loop: Express under nodemon in the container, `app.js` edited on the Mac 10 times, 0.3 s apart (odd: write in place, even: save by rename). Measured from the save to the first response with the new text. With no pause, nodemon dropped 2 to 4 of 30 saves that came about 60 ms after its previous restart, although inotify showed each event in the container; with 0.3 s it restarted for 60 of 60.
- `tsc --watch`: from the save of `src/index.ts` on the Mac to the new `dist/index.js` on the Mac. tsc waits 250 ms itself before it compiles.
- Burst: `git checkout` on the Mac switches 1100 files between two branches: in each of 20 folders 45 files change and 5 are removed, and 20 new folders hold 5 files each.
- Own events: the same commands in the container on the bind mount and on a named volume give the same inotify events, compared after folding repeats.
- Mac files untouched: sha256, mode and mtime of 50 files the test does not change, before and after all rounds, and the files the Mac changed match what the Mac wrote.

### fresh.sh

`bench/scripts/tug/fresh.sh` (`12_fresh.txt`): 67 of 67 pass. The 64 checks of phase 4 still pass. Its file events section now also requires a Mac change to reach native `fs.watch`, chokidar 4 and nodemon without polling, which adds 3 checks; each saw 1 or 2 events.

### Cost

npm ci in a container on the bind mount, with the watcher on (`bind_bench.sh`, 3 runs each after one warm-up, files `20` to `23`):

| | npm ci | find | tar |
|---|---|---|---|
| Phase 4 | 7.53 | 0.210 | 1.89 |
| Watcher off (same build) | 7.41 | 0.221 | 1.94 |
| Watcher on, run 1 | 7.15 | 0.726 | 2.95 |
| Watcher on, run 2 | 7.43 | 0.250 | 2.00 |
| Watcher on, run 3 | 7.37 | 0.251 | 1.94 |

- No slowdown. The watcher got 0 FSEvents callbacks during the runs, because IgnoreSelf drops the guest's own changes inside fseventsd. A second stream on the same folder without IgnoreSelf counted 393,296 events over one bind_bench run.
- The first `find` and `tar` after `npm ci` are slower in every set, watcher on or off (the max column in the files). Run 1's median caught two of them.

A storm on the Mac side: `rm -rf node_modules` (44,439 files) on the Mac while an idle container mounts the folder (`24_mac_rm_cost.txt`).
- The rm took 3.2 to 3.5 s. `tugd` used 1.72 to 1.85 s of CPU in total. That includes the vCPU threads, so it is mostly the guest checking about 50,000 paths.
- A counter in an earlier build showed the watcher thread itself at 0.10 s of CPU for about 1,700 callbacks and 50,000 paths.
- FSEvents asked for no rescan in these storms. When it does, `tugd` walks the folder with `fts`, at most 20,000 paths a callback.

Idle CPU of `tugd`, 3 x 60 s, 60 s after boot (`30_idle_cpu.txt`):

| | % of one core |
|---|---|
| No container (phase 3c: 0.52 to 0.60) | 0.59, 0.56, 0.61 |
| One container, no bind mount | 0.75, 0.68, 0.68 |
| One container bind mounting the 44k file tree | 0.68, 0.66, 0.60 |

With no bind mount the log says `watching no Mac folders` and no stream exists. A watched but quiet folder costs nothing measurable.

### Longer cache times

The new events also drop the guest's cached names and attributes, so longer cache times looked safe for watched folders. They are slower instead (`25_` and `26_bind_bench_*.txt`, two runs of 3 each, back to back):

| Names / attributes | npm ci | find | tar |
|---|---|---|---|
| 5 s / 1 s | 8.90, 8.85 | 0.249, 0.221 | 2.33, 2.12 |
| 0.5 s / 0.1 s (shipped) | 7.50, 7.30 | 0.253, 0.215 | 2.24, 1.93 |

Not investigated further; the short times stay. They also stay the safety net for what events cannot cover: a folder that is not bind mounted by a running container, the first instant of a container's life, and paths past the 20,000 a rescan offers.

### Bugs found on the way

- libkrun lost a looked-up inode when two lookups of the same file raced: one thread took its reference after releasing the lock, and a second insert replaced the first inode that another lookup had already handed out. Under a burst this gave `EBADF` on `lstat`, so chokidar stopped and `inotifywait` could not start. Fixed in `vendor/libkrun/patches/0011-fs-never-lose-a-looked-up-inode.patch`.
- A container started within 0.5 s of its source folder being replaced on the Mac answered `ESTALE` for its whole life. `tug-runc` now drops the guest's cached entries for every bind mount source before the container starts.

### Limits

- Only bind mounts of running containers under `/Users` are watched. `docker run -v` of a folder outside `/Users` does not work in Tug anyway.
- When FSEvents drops details in a burst, Tug walks the whole watched folder (up to 20,000 paths a callback) and watchers get an event for every file in it, changed or not. It happened in each `git checkout` of the test, for every watched folder. Reporting only files that differ was tried: a file the container had already read again looked unchanged, and 13 changed files got no event, so it was dropped.
- Events arrive 15 to 40 ms after the change. A tool that polls `stat` can still see the old state for up to 0.1 s (attributes) or 0.5 s (names), as before.

## 2. x86 images

### Rosetta: not used

- The Rosetta binary checks that it runs under Apple's Virtualization framework through an ioctl on its own file. libkrun answered the first version of that check in 2022 and dropped it in 2024 ("It's been broken for a while and we have no way of supporting it in a reasonable way", commit `0b6a7356`). The current check is a key exchange whose details are Apple's (https://tnk4on.github.io/libkrun-rosetta/ documents it and stops there).
- Answering it would mean reproducing Apple's verification protocol, which works around a protection Apple put in. Tug does not do that. The supported way is `VZLinuxRosettaDirectoryShare` in Virtualization.framework, and Tug runs on Hypervisor.framework through libkrun.
- The supported way to turn on TSO per vCPU is `hv_vcpu_set_sys_reg(vcpu, HV_SYS_REG_ACTLR_EL1, ...)` with bit 1 (EnTSO), available since macOS 15 (`hv_vcpu_types.h`). It is not used yet, see FEX below.

So Tug uses FEX.

### FEX

- `guest/fex/build.sh` builds FEX 2612 from source in a container and installs one static binary as `/usr/bin/fex` in the guest. Three patches in `guest/fex/patches`:
  - 0001: run without FEXServer. Inside a container neither FEX's folder nor a FEXServer is reachable.
  - 0002: do not create `~/.config/fex-emu/AppConfig` in the container. FEX did, in every amd64 container, and printed an error where the home folder was not writable (redis-commander).
  - 0003: turn off Go's asynchronous preemption for Go programs, see below.
- It is linked static, non-PIE, at 0xf00000000000, above the x86 address space. As static-pie it crashed in rpmalloc, whose thread local heap pointer started out null, and after a workaround for that it hung on the second `fork` of any shell pipeline. Both went away when linked non-PIE, and the workaround was dropped.
- `/etc/tug/boot` runs a 132 byte x86-64 program (`exit(42)`) through FEX. If it returns 42, FEX is registered with binfmt_misc for x86-64 and 32-bit x86 (flags `POCF`). Otherwise QEMU is registered as before. `tug status` shows `x86 images  FEX-2612` or `QEMU, FEX did not start`.
- Fallback checked by booting the 16 KiB page kernel, which FEX cannot run on: `tug status` showed QEMU and an amd64 alpine ran (`52_x86_fallback.txt`).

### Speed (`bench/scripts/tug/x86/bench.sh`, 3 runs each, `50_x86_bench.txt`)

| Test, seconds | arm64 | amd64 under FEX | amd64 under QEMU | Phase 2 QEMU |
|---|---|---|---|---|
| `dd 300 MiB \| sha256sum` | 0.87 | 1.52 (1.7x) | 3.13 (3.6x) | 3.26 |
| busybox loop, 1M iterations | 0.91 | 1.34 (1.5x) | 9.11 (10x) | 8.69 |
| node CPU benchmark (`x86/cpu.js`) | 1.23 | 2.40 (1.9x) | 20.7 (17x) | |
| `npm ci`, 44k files, bind mount | 7.51 to 9.25 | 12.3 (1.6x) | 30.5 (4.1x) | |
| redis-commander, start to HTTP 200 | amd64 only | 0.79 | 2.93 | |
| `go build -a ./vet`, Go 1.25, 1 run | 3.18 | 26.4 (8.3x) | 46.9 (15x) | |

- Every node result and every redis-commander page (30,775 bytes) was the same on all three.
- The Go build starts hundreds of short compiler processes. FEX translates each new process's code from scratch, because its code cache needs FEXServer, so short processes pay most. Long running work is 1.5 to 2 times arm64.
- The alpine timings read `/proc/uptime` (0.01 s steps) because busybox `date` has no `%N`.

### Multithreaded correctness (`x86/threads.sh 300`, `51_x86_threads.txt`)

- `x86/mt.go`, built for amd64: 64 goroutines on all CPUs per round, checking atomic and mutex counters, message passing that is right only with x86 memory order, and 4000 sha256 sums over channels. 1039 rounds in 5 minutes, no fault.
- With FEX's x86 memory order turned off (`FEX_TSOENABLED=0`) the same program fails in its first round (24 payload words read before they were written). So the check can see the fault it looks for.
- 8 `sha256sum` of a 256 MiB file at once, 5 rounds: 40 of 40 equal the Mac's `shasum`.
- Go programs crashed under FEX before patch 0003. Building `cmd/vet` with the amd64 Go 1.25 toolchain died in 3 of 3 runs within 0.1 s (`panic: nil pointer dereference`, `fatal error: fault`), and `mt.go` within 20 s. The official `fex-emu-armv8.4` 2612 package from the FEX PPA crashes the same way, on Tug and on OrbStack's kernel, so it is FEX, not this build. With `GODEBUG=asyncpreemptoff=1` everything passed, so the cause is the signal Go uses to preempt a busy goroutine. Patch 0003 adds that setting for Go programs only (FEX checks for Go's build ID note). A user's own `GODEBUG` is kept and extended.

### What is not done

- Hardware TSO. FEX keeps x86 memory order in software, with ordered loads and stores. Using the vCPU's TSO mode needs a guest kernel patch for `PR_SET_MEM_MODEL` (not in mainline; Asahi Linux carries one) that sets ACTLR_EL1 per process, and a libkrun patch that passes the trapped write to `hv_vcpu_set_sys_reg`. With FEX's software ordering off (`FEX_TSOENABLED=0`, unsafe for threads) the node benchmark took 2.11 s against 2.36 s, so hardware TSO could save about 10% there (`53_x86_go_and_tso.txt`).
- Go programs run without asynchronous preemption. A goroutine in a long loop without function calls can hold off the garbage collector and other goroutines until it ends, as in Go before 1.14.

## 3. Leftover vmenet interfaces

Each case ran on its own, with `ifconfig -l` and every vmenet and bridge1xx interface saved after each step (`bench/scripts/tug/interfaces.sh`, snapshots in `results/phase5/interfaces/`, summary in `40_interfaces.txt`).

| Case | Dead vmenet interfaces added |
|---|---|
| a: 10 `tug start` and `tug stop` | 0 |
| b: 5 `kill -9` of a running `tugd` | 0 |
| c: subnet taken by a Mac interface; VM fails after the network started; `kill -9` while booting (3 runs, and 8 more at 0.05 to 0.6 s into boot) | 0 |
| d: a `tugbench-interfaces` compose project with its own network on OrbStack, up then down | 1 per `down` (3 of 3 runs, `41_orbstack_compose_network.txt`) |
| e: 192.168.205.0 held by another vmnet network | 0 |

- Cause: OrbStack. Each `docker compose down` of a project with its own network left one more interface down and in no bridge. Tug was stopped during that test.
- vmnet itself cleaned up after `tugd` and after a test program that held a network, both on a normal stop and on `kill -9`.
- Nothing to fix in Tug. The tests added 4 dead interfaces (vmenet8 to vmenet11), one per OrbStack `compose down`. A reboot of the Mac clears all of them; removing them needs root.
- Case e does not test the .215 fallback the way it was meant to: the holder joined Tug's own bridge on .205 because Tug had started first. Tug's subnet choice skips a /24 that any Mac interface has an address in, and that path is covered by case c.

## Commands

```
swift test -Xlinker -rpath -Xlinker $PWD/build/libkrun-out/lib      # 21 tests
bench/scripts/tug/watch.sh 20 > bench/results/phase5/11_watch.txt
bench/scripts/tug/fresh.sh > bench/results/phase5/12_fresh.txt
bench/scripts/tug/bind_bench.sh watcher-on 3
bench/scripts/tug/x86/bench.sh fex linux/amd64 3                   # arm64: linux/arm64; QEMU: x86/translator.sh qemu first
bench/scripts/tug/x86/threads.sh 300
bench/scripts/tug/interfaces.sh bench/results/phase5/interfaces
```

## Caveats

- The bind_bench runs with the watcher on (files 20 to 23) used a `tugd` with a temporary counter in the watcher, removed afterwards.
- The FEX speed table was taken before patches 0002 and 0003. Patch 0002 changes only where FEX looks for settings, and 0003 only Go programs, so the table holds; the Go build time is with 0003.
- Latency is between the Mac's clock and a line written in the container, read back from the Mac, so it includes the bind mount's own visibility of that line.
