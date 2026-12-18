# Android phase 1d: extra instances like browser tabs

Branch `feat/android-runtime`, 2026-12-15. Plan: `research/android.md`, 2.8 and phase 1d. Same dev tugd as phase 1b
(`TUG_HOME=~/.tug-android-rt`, 4 CPUs, 5,120 MiB), on an M4 Pro shared with two other dev VMs, so the load average
and the Mac's free memory sit next to each number. Raw output in `bench/results/android-phase1d/`, run 3 in `run3/`
and run 4 in `run4/`. Scripts: `spike/android/rt-phase1d.sh` (the series, one step per call: `handout`, `thaw`,
`idle`, `ksm [relocate]`, `five`), `rt-mac-sample.sh` (tugd's footprint, vmmap's
swapped column and the Mac's compressor), `rt-ksm-watch.sh` (KSM every 10 s), and phase 1b's `rt-boot.sh` and
`rt-mem.sh`. "Mac" is Tug's `hostMemoryBytes` after 100 s idle and one compaction, as in phase 1b.

Every number below comes from a run unless it says otherwise.

## Result against the targets

| | Phase 1b | Phase 1d | Target |
|---|---|---|---|
| One idle Android on the Mac | 1,262 to 1,383 MB | 1,078 to 1,096 MB | |
| Extra instance, frozen | 230 to 350 MB | run 5, zstd: 66 and 114 MB on the Mac (paired, two fresh VMs), 84 to 103 MB inside the VM; before run 5, about 155 MB inside the VM | 100 MB |
| Extra instance, idle | 420 to 540 MB | 313 MB (run 4, used VM); 345 to 416 MB (run 5, fresh VMs) | |
| New instance to its first window | 10.2 to 10.4 s (cold boot) | 0.44 s from the spare (median of 5, 0.44 to 0.47); 10.2 to 10.8 s cold | under 1 s |
| Thaw to a window | 0.61 s (not compressed) | 0.45 s from zram (median of 5, 0.38 to 0.46) | |
| App open: Settings' cold start, `am start` to its window | | 0.33 to 0.43 s | under 300 ms |

Run 4 (2026-12-16) is in `run4/`; its numbers are in sections 1, 2, 4 and 6. Run 5 (2026-12-16, the merged tree) is
in `run5/` and section 6. Run 6 (2026-12-16, per-CPU free lists) is in `run6/` and section 7. Run 7 (2026-12-16,
Settings with no window after a boot) is in `run7/` and section 8. Every timing and memory line in the raw files
carries the load average and the Mac's free memory.

## 1. Frozen instances give their memory back

**macOS does not compress a frozen instance on its own.** One idle Android was frozen and watched every 30 s for
6 minutes (`mac-compress-frozen.txt`, free 57 to 63 percent, load 2.8 to 16 from other work). tugd's footprint
went from 940 MB idle to 802 MB frozen in the first minute and then stayed at 802 MB to the end. vmmap's swapped
column for guest memory (what macOS compressed or swapped) stayed between 89 and 127 MB. With this much free memory
macOS leaves the pages where they are, and a compressed page still counts in tugd's footprint at its full size.
So zram is the only thing that shrinks a frozen instance, and it does so whatever the Mac's pressure.

**What freezing now does** (`guest/agent/android/compress.go`): it freezes the cgroup, then asks the kernel to page
out every mapping of the frozen processes (`process_madvise(MADV_PAGEOUT)`), then reclaims the cgroup's anonymous
memory three times with `memory.reclaim ... swappiness=max`, then compacts. The swap is a zram device the agent adds
the first time something freezes, sized to the VM's RAM (zram allocates only what it holds), with
`vm.swappiness=0` so that only this reclaim uses it: Docker's containers and tug-agent's own page cache reclaim
never swap.

**Compression ratio, LZO-RLE** (the only compressor Tug's kernel has), from `/sys/block/zram1/mm_stat` with one
frozen instance:

| Run | Data in | Compressed | zram's memory | Ratio |
|---|---|---|---|---|
| First test, one reclaim pass | 241 MB | 56 MB | 59 MB | 4.3 to 1 |
| Same, after a second pass | 263 MB | 64 MB | 67 MB | 4.1 to 1 |
| Run 3 | 235 MB | 56 MB | 59 MB | 4.2 to 1 |

Run 5 rebuilt the kernel with zstd for zram: 266 to 271 MB took 50 MB, against 62 to 72 MB with lzo-rle (section 6).

**What a frozen instance still holds** (its cgroup, `run3/mem-frozen-spare.txt`): 53 MB of kernel memory (17 MB page
tables, 18 MB slab, 9 MB kernel stacks, 6 MB vmalloc), about 21 MB of anonymous pages the reclaim does not take
(two hand-run passes later took them, so they are most likely pages ksmd had just scanned; some may be KSM pages
shared with the running instance), and its 59 MB in zram.

**The Mac's cost of one frozen instance**: the frozen spare against no spare, the running instance idle in both.

| Run | Mac with the frozen instance | Mac without | Cost | Free, load |
|---|---|---|---|---|
| Before `MADV_PAGEOUT`, one reclaim pass | 1,311 MB | 1,086 MB | 225 MB | 58 to 59 %, 1.6 to 2.7 |
| `MADV_PAGEOUT` added (run 1) | 1,142 MB | 1,091 MB | 51 MB | 57 to 58 %, 3.0 to 4.7 |
| Run 3 | 1,183 MB | 1,078 MB | 105 MB | 54 to 56 %, 2.7 to 3.5 |

The first row's extra 130 MB was page cache charged to the running instance that only the frozen one mapped; it
went when the frozen instance was killed. Paging out the frozen processes' mappings removed it. Between runs 1 and
3 the same setup differs by 54 MB, about the run-to-run noise phase 1b saw on one instance, so the honest figure is
50 to 105 MB: at the 100 MB target, not safely under it.

**Thaw from zram to a window** (run 4, `run4/thaw-*.txt`): one idle instance frozen for 60 s, which put 210 to
243 MB of it in zram, then `tug android thaw` and `am start` of Settings, timed to the window tugd reports.

| Run | Thaw command | `am start` returned | Settings' window | Load, free |
|---|---|---|---|---|
| 1 | 0.02 s | 0.10 s | 0.45 s | 3.25, 68 % |
| 2 | 0.03 s | 0.10 s | 0.45 s | 2.82, 69 % |
| 3 | 0.02 s | 0.10 s | 0.38 s | 2.92, 69 % |
| 4 | 0.03 s | 0.10 s | 0.46 s | 2.28, 70 % |
| 5 | 0.02 s | 0.10 s | 0.38 s | 1.98, 70 % |

Median 0.45 s, range 0.38 to 0.46 s. Phase 1b's 0.61 s was without compression; pages coming back from zram do not
show in this number. The window poll runs every 50 ms, so each figure can be up to 50 ms late.

**Five instances** (run 4, `run4/five-*.txt`), the spare killed so only named instances count:

| Setup | Mac | VM used | Load, free |
|---|---|---|---|
| One running, four frozen | 2,874 MB | 4,006 MB | 2.80, 66 % |
| Two running, three frozen | 2,755 MB | 4,041 MB | 2.33, 67 % |

The Mac kept 66 % free, so both ran. They do not give a clean per-instance Mac cost: this VM had by then booted 15
instances and run the other steps, and Tug's `hostMemoryBytes` keeps pages the guest touched earlier until free
page reporting returns them, which is why two running cost less than one running here. What a frozen instance
holds inside the VM is clean (`five-2-3-frozen-detail.txt`): its cgroup 85 to 89 MB (50 to 52 MB kernel memory, of
which 18 MB page tables and 18 MB slab; 22.5 MB shmem; 12 MB anonymous; 23 to 25 MB file), plus about 69 MB in zram
(207 MB of zram for three frozen). So about 155 MB each inside the VM, over the 100 MB target. The shmem
(ashmem and memfd) is the clearest next cut: the reclaim does not move it to zram.


**The Mac's cost of an extra idle instance** (run 4, `run4/idle-*.txt`, the phase 1b method): android and gold1
idle with the spare frozen, 2,560 MB (load 2.19, 69 % free); gold1 stopped, the same 100 s and compaction, 2,247 MB
(load 4.56, 70 % free). An extra idle instance costs 313 MB, against 420 to 540 MB in phase 1b. Both numbers come
from a VM that had already run the hand-out and thaw steps, so its baseline (2,247 MB for one idle Android and a
frozen spare) is higher than run 3's 1,183 MB; only the difference is comparable.

## 2. More merging

Built: `dalvik.vm.extra-opts=-Xnorelocate` in `guest/android/props`, and ksmd at 1,000 pages per 20 ms for a minute
after an instance boots or thaws, then back to 100 (`merging.go`).

**With and without `-Xnorelocate`** (run 4, `run4/ksm-*`): the same setup both times, every instance stopped
first, then android and gold1 cold-booted and left idle with a frozen spare behind them, KSM watched every 10 s for
240 s, then 100 s idle, a compaction and a sample. For the run without the flag the line was removed from the VM's
`props` before the boots (`getprop dalvik.vm.extra-opts` empty in `ksm-relocate-boot.txt`, `-Xnorelocate` in
`ksm-norelocate-boot.txt`).

| | KSM profit at 40 s | at 70 s | settled (240 s) | Pages merged in zygote64, system_server | Load, free |
|---|---|---|---|---|---|
| `-Xnorelocate` | 493 MB | 769 MB | 738 MB, 775 MB at the sample | 4,248, 5,320 | 2.6 to 4.3, 67 to 69 % |
| relocating | 138 MB | 232 MB | 226 MB, 238 MB at the sample | 874, 1,452 | 2.0 to 3.1, 66 to 67 % |

So the flag is worth about 510 to 540 MB of merging with two running instances and a spare: three times what
relocating gets. Tug's `hostMemoryBytes` did not show it (2,443 MB with the flag, 2,371 MB without), because the
VM keeps the pages it touched earlier in its life until free page reporting returns them; the merging itself is
in KSM's own counters.

Earlier, from run 3 with the flag only:
- One instance plus a spare booting behind it: KSM's profit reached 324 to 337 MB 40 to 50 s after start and stayed.
- ksmd's CPU: 4 to 12 percent of one core during the fast minute, 0 to 3 percent after it (phase 1b: 2 to 3).
- A new instance merges within about 40 s, close to the 30 s asked for.

## 3. Golden /data

Built (`template.go`): after an image's first boot the agent marks it set up (`device_provisioned` and
`user_setup_complete`, which nothing in the stripped image sets, so Settings closed itself on open), waits 5 s,
freezes the instance and copies its `/data` to `/var/lib/tug/android/templates/<image hashes>`, leaving out the
Android ID key. New instances get a plain `cp -a` of it: the data disk is ext4 without reflinks and the template is
12.6 MB, so overlayfs would save little and add risk.

Measured once (`run3/boot-golden-data.txt`, load 3.5 to 3.9): start to `sys.boot_completed` 10.63 s, to Settings'
window 10.96 s; the instance's `/data` 13.2 MB. So the copy saves no boot time over an empty `/data` here (phase 1b:
11 s); Android's boot is the cost, not first-boot setup. What it buys is a known, provisioned start.

**Bug found and fixed in run 4** (`779aaf0`): every instance made from the template came up with the template's
address. Android 13 keeps its ethernet settings in the tethering module's folder
(`/data/misc/apexdata/com.android.tethering/misc/ethernet/ipconfig.txt`) and makes that copy from
`/data/misc/ethernet/ipconfig.txt` only when it is missing. The agent writes the second file at each boot, but the
template carried the first, holding the address of the slot the template was made in (192.168.240.5, slot 3). An
instance in any other slot took that address, collided with slot 3's, and was unreachable: adb, and so the 10 s
`adb connect` failures below. Seen in run 4's first try (`run4/first-try/`): spares in slot 5 failed `adb connect`
after 10 s, those in slot 3 did not; `ip addr` in both namespaces showed 192.168.240.5. The agent now removes the
tethering copy before each boot, so Android rebuilds it from the file the agent wrote. After the fix, gold1 (slot 4)
cold-boots with `adb connect` succeeding in 1.9 s (`run4/idle-boot.txt`) and hand-outs to slot 5 connect at once.

## 4. Frozen spare

Built (`spare.go`, tests in `spare_test.go`): after the first `tug android start` in a VM's life, the agent boots a
spare (`.spare`, a name no user can give, hidden from `list`) behind the user's instance, then freezes and
compresses it. `tug android start <new name>` takes it over: the folder is renamed, the slot (address, adb port)
comes with it, and the next spare boots. What runs (cgroup, runc container, network namespace, runtime folder) is now
named by slot instead of name, so a hand-out renames nothing that runs.

**Start to first window from the spare** (run 4, `run4/handout-*.txt`): the spare frozen and left 60 s, then
`rt-boot.sh hand<N>`: `tug android start` (with its `adb connect`), `getprop sys.boot_completed` until 1, `am start`
of Settings, until tugd reports a new window. The instance is stopped and deleted after each run, and the next run
takes the next spare.

| Run | Start returned | Boot completed seen | Settings' window | Spare's cgroup, in zram | Load, free |
|---|---|---|---|---|---|
| 1 | 0.05 s | 0.11 s | 0.45 s | 82 MB, 348 MB | 4.34, 67 % |
| 2 | 0.04 s | 0.10 s | 0.44 s | 236 MB, 327 MB | 3.69, 66 % |
| 3 | 0.04 s | 0.11 s | 0.44 s | 190 MB, 304 MB | 2.78, 68 % |
| 4 | 0.04 s | 0.13 s | 0.47 s | 134 MB, 313 MB | 3.61, 72 % |
| 5 | 0.04 s | 0.11 s | 0.44 s | 244 MB, 298 MB | 3.05, 69 % |

Median 0.44 s, range 0.44 to 0.47 s: under the 1 s target. Where it goes: the hand-out and thaw are 0.04 s
(rename, thaw, reply, and an `adb connect` that is already up); Android answers `getprop` by 0.10 to 0.13 s; the rest,
0.33 to 0.36 s, is Settings starting as a new process and drawing its first frame. Pages coming back from zram did
not show up as a separate cost. The "in zram" column is `memory.swap.current`, what the spare had swapped out; how
much was still in the cgroup when it was handed out varied with how far its compression had got in 60 s.

Run 4's first try (`run4/first-try/`, before `779aaf0`) had one run at 10.48 s, all of it the failed `adb connect`
of section 3's address bug. The second try (`run4/suspect-gmstest/`, 0.45 to 0.49 s) is set aside: another agent's
adb reached this VM's slot 0 instance through the same port number during it and installed an app there. The
table above is the third try, on a fresh slot 0 instance from the golden /data.

## 5. adb across a freeze

Not reproduced, so nothing was changed. The Mac's adb server stayed connected through each of these
(`adb-*.txt`):
- a 60 s freeze, then `adb shell` and `adb install -r` of F-Droid's APK after the thaw (the install took 18 s, with
  the instance's memory coming back from zram);
- an `adb shell` started while frozen: it waited and finished after the thaw;
- `adb disconnect` and `adb connect` while frozen, as after an adb server restart: the device shows `offline`, and
  is back to `device` 3 s after the thaw;
- the same with the instance frozen for 150 s.

The path is the Mac's adb, tugd's forwarded port, the agent's relay on the VM's 127.0.0.1, then adbd in the
instance's network namespace. The kernel keeps every TCP socket on it open and acknowledging while Android's
processes are frozen, so nothing on it sees a freeze. Phase 1b's failure stays unexplained; one candidate, not
tested, is an adb client older than 34 that does not retry an offline TCP device.

Found instead: `tug android start` of an instance that cold-boots waited 10 s in `adb connect`
(`run3/boot-golden-data.txt`, "failed to connect") and the device then stayed unlisted. The cause was not adbd
starting late but section 3's address bug (gold1 is in slot 4). Fixed with it in `779aaf0`; on a cold boot
`adb connect` now returns "connected" in 1.6 to 2.2 s, before adbd is up, and the device is listed as `device`
once Android has booted (`run4/idle-boot.txt`, `run4/five-boot.txt`).

## 6. Run 5: the merged tree, a frozen instance near 100 MB, clean Mac costs

Merged tree (`42e4535`) built as in `bench/android-merged.md` with `BUILD_CONTEXT=tug-android-rt`: kernel, libkrun
(26 patches), agent (vet and tests pass), compositor, rootfs, `./build.sh`. Script: `spike/android/rt-run5.sh`, which
restarts the dev tugd before every setup, so each number below is from a fresh VM. Same method as before: 100 s idle,
one compaction, 15 s, then Tug's `hostMemoryBytes`. Android boots from the images (loop mounts); this home has no
DAX tree. Another agent's dev VM (`~/.tug-android-gpu`) ran at the same time.

**adb port step** (`run5/adb-port.txt`). Port 15565 was already held on the Mac by the other agent's tugd, so my own
`nc -l 127.0.0.1 15565` failed with "Address already in use" and the test ran against that real holder.
`tug android start` printed `connected to 127.0.0.1:15665` and `android is running, adb at 127.0.0.1:15665`;
`tug android list` showed 15665; `lsof` showed this home's tugd listening there. A property set through
`tug android shell android` (`debug.tug.mark rt5-1797405202`) came back from `adb -s 127.0.0.1:15665 shell getprop`,
so adb on 15665 reached this instance. Load 4.13, 62 % free.

**What the reclaim left.** A new spare's cgroup kept about 22 MB of anonymous memory and 2.4 MB of shmem after
`compressFrozen` (run 4's 22.5 MB "shmem" was this; here shmem itself was 2.4 MB). A manual `memory.reclaim` of 40 MB
a few seconds later took both, down to 0.8 MB anon and 0.16 MB shmem. Watching it every 0.5 s showed the pages
deactivated by the agent's passes but not evicted. Waiting for `cgroup.events` to say `frozen 1` before paging out
changed nothing (two runs below), so it was dropped. What fixed it (`122973a`): each pass asks `memory.reclaim` for the
cgroup's anon plus shmem, up to 5 passes until under 2 MB, instead of all of `memory.current`, which is mostly file
pages an anon-only reclaim may not take. A named freeze (`tug android freeze` of a running instance) had left only
3.4 MB before the fix.

**zstd for zram** (`8ad2ae1`): `CONFIG_ZRAM_BACKEND_ZSTD` and `CONFIG_ZRAM_DEF_COMP_ZSTD` in `tug.fragment`, so the
zram device the agent adds uses zstd (`comp_algorithm` reads `[zstd]`). Docker still runs on that kernel
(`run5/zstd-docker-check.txt`: `docker run alpine` printed `6.18.66-tug`).

**A frozen spare, step by step** (`run5/frozen-*.txt`; one idle instance with Settings opened and closed, the spare
frozen behind it; one fresh VM per row). "In the VM" is the spare's cgroup plus zram's `mem_used_total`.

| Build | Spare's cgroup | of it anon + shmem | of it kernel | zram used (data in) | In the VM | Mac | Load, free |
|---|---|---|---|---|---|---|---|
| Merged, lzo-rle (a) | 78.0 MB | 24.3 MB | 53.6 MB | 63.7 MB (251 MB) | 141.6 MB | 1,324 MB | 12.34, 62 % |
| Merged, lzo-rle (b) | 68.8 MB | 15.0 MB | 53.7 MB | 63.5 MB (251 MB) | 132.3 MB | 1,333 MB | 2.34, 61 % |
| Wait for `frozen 1` (a), dropped | 76.2 MB | 24.3 MB | 51.8 MB | 62.5 MB (247 MB) | 138.7 MB | 1,318 MB | 1.90, 59 % |
| Wait for `frozen 1` (b), dropped | 74.3 MB | 24.2 MB | 49.9 MB | 61.6 MB (244 MB) | 135.9 MB | 1,307 MB | 1.94, 62 % |
| Reclaim fix, lzo-rle (a) | 54.8 MB | 1.0 MB | 53.7 MB | 72.0 MB (274 MB) | 126.8 MB | 1,320 MB | 2.43, 62 % |
| Reclaim fix, lzo-rle (b) | 42.7 MB | 1.0 MB | 41.5 MB | 61.8 MB (288 MB) | 104.5 MB | 1,274 MB | 2.51, 62 % |
| Reclaim fix, zstd (a) | 52.7 MB | 1.0 MB | 51.7 MB | 50.6 MB (271 MB) | 103.3 MB | 1,321 MB | 2.19, 62 % |
| Reclaim fix, zstd (b) | 53.1 MB | 1.0 MB | 52.0 MB | 50.3 MB (266 MB) | 103.4 MB | 1,318 MB | 4.00, 62 % |
| Reclaim fix, zstd, paired (a) | 53.3 MB | 1.0 MB | 51.5 MB | 50.0 MB (319 MB) | 103.3 MB | 1,323 MB | 2.56, 57 % |
| Reclaim fix, zstd, paired (b) | 40.8 MB | 1.0 MB | 39.6 MB | 43.3 MB (285 MB) | 84.1 MB | 1,228 MB | 2.67, 59 % |

zstd stores the same 266 to 271 MB in 50 MB where lzo-rle took 62 to 72 MB for 244 to 288 MB. The kernel memory
(page tables 14 to 19 MB, slab 14 to 19 MB, kernel stacks 7 to 9 MB, vmalloc 5.6 MB) is now half of what a frozen
instance holds, and none of it can go to zram.

**The Mac's cost of the frozen spare.** The two "paired" rows also killed the spare in the same VM and sampled again
after the same 100 s and compaction: 1,323 to 1,209 MB (114 MB; load 1.94, 60 % free) and 1,228 to 1,162 MB (66 MB;
load 2.26, 60 % free). Against a separate fresh VM with one idle instance and no spare (1,198 MB with lzo-rle, load
3.10, 61 %; 1,269 MB with zstd, load 3.41, 62 %), the unpaired zstd rows give 49 to 123 MB: the baseline alone moves
71 MB between fresh VMs, so only the paired figures are a per-instance cost. Before the fixes the unpaired figure was
126 to 135 MB against the 1,198 MB run; no paired run was made on the old build.

**Thaw from zstd to Settings' window** (`run5/thaw-zstd/`, `rt-phase1d.sh thaw`, the instance frozen 60 s each
time, 243 to 499 MB in zram): 0.49, 0.39, 0.37, 0.47, 0.38 s; median 0.39 s, range 0.37 to 0.49 s, load 2.65 to
6.27, 58 to 63 % free. lzo-rle in run 4: median 0.45 s, 0.38 to 0.46 s. zstd's slower decompression does not show.

**Clean Mac costs, one fresh VM per setup** (`run5/one-zstd.txt`, `two-zstd.txt`, `five-zstd.txt`; zstd and the
reclaim fix; spare killed in each so only named instances count):

| Setup | Mac | VM used | Guest MemFree | Load, free |
|---|---|---|---|---|
| One idle | 1,269 MB (1,198 MB in the lzo-rle run) | 867 MB | 4,186 MB | 3.41, 62 % |
| Two idle | 1,614 MB | 1,234 MB | 3,883 MB | 3.94, 63 % |
| One running, four frozen | 2,333 MB | 2,091 MB | 3,535 MB | 4.38, 49 % |

- A second idle instance costs 345 MB against the zstd one-idle run, 416 MB against the lzo-rle one (run 4 on a used
  VM: 313 MB).
- The four frozen instances hold 52, 54, 57 and 53 MB in their cgroups and 198 MB of zram together (1,107 MB stored),
  about 104 MB each inside the VM. Yet the Mac paid 1,064 MB more than one idle instance, 266 MB per frozen instance.
  The guest's own free memory accounts for 651 MB of that (MemFree 3,535 against 4,186 MB). The remaining ~410 MB
  is memory the guest freed but the Mac did not take back. Each frozen instance was a cold boot, and each was followed
  by a spare that booted, froze and was killed. Free page reporting gives back only free 128 KiB blocks, and each
  frozen instance's 50 MB of page tables, slab and stacks is spread across memory. That reading is from the numbers,
  not checked block by block.

**Play services stub on Tug's runtime** (`run5/gms.txt`, test app `dev.tug.gmstest` from the gms branch, installed
with adb on the instance's port; load 4.70 to 2.95, 53 to 58 % free):
- `GoogleApiAvailability` 0 SUCCESS, `getToken()` `tug:dev.tug.gmstest:5a4df2db5a2dfb80047eabb6419ab075`, 0.18 s
  after the check, and `onNewToken` the same, as on the gms branch.
- The stub's process: there 2 s after the call, gone at 5 s; logcat `Process com.google.android.gms (pid 1365) has
  died: cch+5 CEM` 5 s after the request, as the gms branch saw. The 10 s in `bench/android-merged.md` did not repeat.
- Push to the app with its process killed (`kill -9` through `tug android shell`): `sent to dev.tug.gmstest`, exit
  0; Firebase's service start was refused in the background and Firebase posted the notification itself:
  `dumpsys notification` shows it on `fcm_fallback_notification_channel` with `android.title` "Killed title" and
  `android.text` "Killed body". The push step took about 30 s from the kill to the stub's log line; not looked into.
- First try (`run5/gms-unpatched-*.txt`): availability 9 SERVICE_INVALID. The rootfs was built without
  `guest/android/gms/build.sh`, whose patched `services.jar` (signature spoofing) is not in git
  (`.gitignore`). After that build, with the framework, dexpatcher and key copied from `~/hehe/tug-android-gms`, the
  rerun above passed. The run 5 memory figures were taken before this rebuild, on the stock `services.jar`.

**Mistake.** Once I ran `build/tug/bin/tug android list` without `TUG_HOME`, so it went to the installed Tug, which
answered `unknown request android`. Nothing was changed there. Also `adb` on 15565 answered `device offline` for
the first gms try, right after this home's tugd took 15565 back from the other agent's tugd. The only log line that
try printed came from my own push, so it reached this instance; it is set aside all the same.

## 7. Run 6: the freed memory the Mac kept was on per-CPU free lists

Run 5 found that with one running and four frozen instances the Mac paid about 410 MB more than the instances held.
Run 6 found where it sat. Linux keeps a short list of freed pages for each CPU (one per CPU and memory zone), so the
next allocation on that CPU does not take the zone's lock. Since Linux 6.7 the kernel sizes these lists itself and
grows them after a burst of frees, up to 93 MiB per CPU and zone in this VM. Freezing an instance (its memory goes
to zram) and killing a spare each free hundreds of MB at once, so the lists grew to about 190 MiB on 4 CPUs and stayed
there. A page on such a list is not free as far as the buddy allocator, `MemFree` or free page reporting can tell: it
never merges with its free neighbours, so the 128 KiB block around it is never reported and the Mac keeps all of it.
Capping the lists at the kernel's own floor of 4 x batch (252 pages, 1 MiB per CPU and zone) took the Mac's cost of
one running and four frozen from 2,105 to 2,277 MB down to 1,655 MB (1,619 MB when the frozen instances were handed-out spares), and one idle instance from 1,226 to 1,308 MB down to
1,140 to 1,149 MB. Thaw and hand-out stay under 0.5 s, and Docker is not slower in what was measured (below). The change is one setting on the kernel command line
(`sysctl.vm.percpu_pagelist_high_fraction=10000` in `Sources/tugd/Machine.swift`).

Branch `feat/android-runtime` at `40f7cac` plus this change. Dev home `~/.tug-android-rt` made fresh (4 CPUs,
5,120 MiB, subnet 192.168.234.0), images copied from `~/hehe/tug-android/build/android/images` with the release JSON
from `build/android-seed`. Script `spike/android/rt-run6.sh`, which restarts the dev tugd before every setup like run 5,
and the same metric: 100 s idle, one compaction, 15 s, then Tug's `hostMemoryBytes` (the line "Mac hostMemoryBytes" in
each file). Another agent's GPU dev VM ran on the Mac the whole time, and from 16:40 the Mac's free memory fell from
about 62 to 49 to 57 %.

**A map of what the Mac holds.** `spike/android/rt-blocks.sh` takes one snapshot: `rt-blocks.py guest` reads
`/proc/kpageflags` in the VM and sorts each 128 KiB block of guest RAM by its pages (free, anon, file, slab, page
table, reserved, other); then `vmmap -v` of tugd gives the resident size of each block, since patch 0015 maps every
block as its own purgeable region (40,960 regions of 128 KiB at 0x7000000000 for guest address 0x80000000). The join
says how much the Mac holds of each block beyond the pages the guest uses in it. Free pages are counted from each
buddy head over as many pages as its address alignment allows; the count matches `MemFree` within 20 MB.

**Reproduced** (before the change, fresh VM per row):

| Setup | Mac | Mac holds beyond guest used: whole free blocks / partly free, only anon and file / partly free, with kernel pages | Load, free |
|---|---|---|---|
| One idle (`one-a.txt`) | 1,308 MB | 14 / 23 / 111 MB | 2.40, 64 % |
| One idle (`one-b.txt`) | 1,226 MB | 69 / 4 / 45 MB | 2.22, 62 % |
| One running, four frozen (`five-a.txt`) | 2,277 MB | 61 / 103 / 347 MB | 2.58, 64 % |
| One running, four frozen (`five-b.txt`) | 2,105 MB | 49 / 25 / 274 MB | 2.72, 63 % |

Four frozen instances cost 969 and 879 MB against the paired one-idle runs, 220 to 242 MB each (run 5: 266). In
`five-a`, against `one-a`, the 969 MB split into 598 MB more guest pages in use, 363 MB more free guest memory the
Mac still held, and 8 MB elsewhere. The free memory it held sat almost all in blocks that also had a page the scan
could not call movable, and those pages were mostly "other": no flags, not mapped, in no memory cgroup.

**Telling the candidates apart.**
- Outside the mapped guest RAM (Hypervisor.framework's own memory, stage-2 tables, tugd): the guest RAM blocks
  account for all but 15 to 90 MB of the footprint in every snapshot, one instance or five (vmmap rounds the
  footprint to 0.1 GB, so this is coarse), so nothing there grows with frozen instances.
- The double count of `bench/memory-return.md` section 1: each block's resident size is what the footprint charges
  (the per-region sizes add up to it), and patch 0015 already charges a page once.
- Page cache, slab, zram: `drop_caches` and a compaction on the five VM (`five-a.txt`, `five-b.txt`, second
  sample) moved the Mac by 19 MB and 16 MB. Compaction took the movable-only blocks (103 to 9 MB in `five-a`) but
  the blocks with kernel pages grew (347 to 435 MB): dropped cache left more holes next to kernel pages.
- Smaller reclaim blocks: in `five-a`, 64, 32 or 16 KiB blocks would have returned at most 144, 263 or 356 MB of
  what the Mac held there; each block costs XNU about 300 bytes over all of guest RAM (`bench/memory-return.md`).
- Per-CPU free lists (`five-b-pcp-drain.txt`): on the `five-b` VM they held 196 MiB (50 in the DMA zone, 146 in
  Normal), against 36.6 MiB (9,373 pages) in the Normal zone on the one-idle `one-a` VM; that VM's DMA zone was not
  recorded. The kernel's limits were `high_min` 3,215 and `high_max`
  23,755 pages per CPU and zone. Writing 10000 to `/proc/sys/vm/percpu_pagelist_high_fraction` at run time cut
  them to 6 MiB within 16 s; `MemFree` rose 185 MB and the Mac went from 2,061 to 1,703 MB in 50 s, 358 MB. The
  map then showed 50 / 26 / 78 MB held beyond used, the level of one idle instance, and smaller blocks would have
  returned at most 87 MB more.

So the 410 MB was mostly free pages parked on per-CPU lists and the free memory around them. The lists also explain
part of run 5's `MemFree` drop: pages on them are not counted as free.

**The change** (`Sources/tugd/Machine.swift`): `sysctl.vm.percpu_pagelist_high_fraction=10000` on the kernel
command line. With a fraction set, the kernel sizes each list as the zone's pages over the fraction and the CPUs,
and never below 4 x batch, a floor the kernel applies itself (before Linux 5.14 the default was 6 x batch). 10000 lands on that floor for any VM Tug makes. In
the VM: `percpu_pagelist_high_fraction` reads 10000, `high` 252 pages, lists 1.6 and 2.6 MiB.

**After, fresh VM per row:**

| Setup | Mac | Held beyond used | Load, free |
|---|---|---|---|
| One idle (`one-c.txt`) | 1,140 MB | 77 / 0 / 49 MB | 2.39, 62 % |
| One idle (`one-d.txt`) | 1,149 MB | 83 / 0 / 46 MB | 3.03, 51 % |
| One running, four frozen (`five-c.txt`) | no sample | | |
| One running, four frozen (`five-d.txt`) | 1,655 MB | 77 / 0 / 62 MB | 4.58, 54 % |
| The same, each frozen instance a handed-out spare (`handout-after.txt`) | 1,619 MB | 79 / 1 / 65 MB | 4.21, 57 % |

`five-c.txt` stops after the third instance booted, so it has no sample, and it is not counted; tugd was stopped
under it (section 8). Against the one-idle runs above, one running plus four frozen costs 506 to 515 MB more (`five-d` against
`one-d` and `one-c`), 127 to 129 MB per frozen instance, and 470 to 479 MB with handed-out spares, 118 to 120 MB each.
Before the change it was 969 and 879 MB, 220 to 242 MB each. Thaw to Settings' window: median 0.45 s before
(0.44 to 0.47), 0.46 s after (0.37 to 0.49). Hand-out to Settings' window: median 0.44 s before (0.44 to 0.46), 0.47 s
after (0.46 to 0.49) (`thaw-before`, `thaw-after`, `handout-time-before`, `handout-time-after`). The "after" runs
ran while another agent's GPU VM used the Mac, so the hand-out difference needed the A/B below.

**Docker, checked after the change** (`alloc-twice.txt`, `bench/scripts/tug/mem/alloc_twice.sh`, fresh VM with
`percpu_pagelist_high_fraction` reading 10000, 4 CPUs, 5,120 MiB). A container writes 3 GiB into a 4 GiB tmpfs, deletes
it, waits, and does it again. Every 2 s the script prints the VM process's footprint, in MB:

| | First fill | After the first delete | Second fill | After the second delete |
|---|---|---|---|---|
| Footprint | 4,925 to 4,933 | under 3,000 after 8 s, under 2,000 after 14 s, 1,777 to 1,794 at 60 s | 4,860 to 4,865 | under 3,000 after 8 s, under 2,000 after 14 s, 1,789 to 1,796 at 60 s |

The container ran, the memory went back to the Mac in about 14 s, and the second fill grew the footprint by the same
amount as the first. The idle footprint before the first fill was still settling (2,814 falling to 1,872 over 10 s);
it ended 80 to 95 MB under that. The earlier Tug result (`bench/memory-return.md`, "Fill 3 GiB, free it, fill it again", 8 GiB VM, before this
setting) was 1,773 before, 4,861 and 4,778 on the fills, and 1,758 to 1,781 about 13 s after each delete, so the
return is as fast as before. During the run the Mac itself was short of memory (free 91 to 2,090 MB, the compressor
holding 5.1 to 5.8 GB). A first attempt on a VM that a killed run had filled is not used (the script cannot build
`bench/tmp/procmem` when `bench/tmp` does not exist; `env.sh` now creates it).

**What the setting costs Docker** (`pcp-cost.txt`, `spike/android/rt-pcp-cost.sh`; one VM, six rounds, the setting
switched at run time between 0, the kernel's own sizing, and 10000, the floor, with the order alternating each round).
Each line times 20 x `docker run --rm alpine true` (median of the 20), then 2 GiB written into a tmpfs by one process,
then 4 x 512 MiB by four at once. The script had never run; I added the per-round range of the 20 starts and the
alternating order. Median of the six rounds, with the lowest to highest round:

| Measure | Off (0) | On (10000) | On against off |
|---|---|---|---|
| Container start, median of 20 | 0.1145 s (0.113 to 0.117) | 0.1145 s (0.114 to 0.118) | 0 % |
| 2 GiB fill, one process | 0.426 s (0.399 to 0.434) | 0.410 s (0.389 to 0.432) | -3.8 % |
| 4 x 512 MiB fill, four at once | 0.179 s (0.165 to 0.239) | 0.185 s (0.169 to 0.202) | +3.6 % |

Nothing is over 5 %, and every difference sits inside the spread between rounds (the off range of the four-way fill
includes one 0.239 s round, the first). Each timing includes `docker exec`, about 0.1 s of the four-way figure, so a
small allocation cost would show less than its real size here. Mac load was 2.4 to 3.3 and the Mac's free memory was
not recorded per round. The fills time only the allocation side; the free side is covered by the footprint run above.

**Hand-out with the setting off and on** (`handout-ab.txt`, `rt-run6.sh handout-ab`; one VM, eight hand-outs, the
setting switched before each, the previous hand-out's instance stopped and deleted, spare frozen 60 s first). To the
first window of Settings: off 0.50, 0.47, 0.48, 0.49 s, median 0.485 s; on 0.46, 0.51, 0.45, 0.49 s, median 0.475 s.
Load 2.35 to 3.40, 62 to 64 % free. The setting does not change the hand-out. The 0.44 s median before and 0.47 s
after in the runs above was not reproduced with the setting off (0.47 to 0.50 s here), so the gap follows the run or
the Mac, not the setting; I did not isolate which. Four runs per setting is too few to see less than about 0.03 s.

**Not checked.** The Mac's memory with more than five instances. Whether 10000 is right for a VM with more CPUs or
a different size (the floor is set per zone and CPU, so the lists total about 2 MiB per CPU here; a VM with many CPUs
holds more). The effect on a database container's allocation (`bench/final-benchmarks.md` workloads were not rerun).
The map's scan of `/proc/kpageflags` was not repeated for the Docker VM. The raw per-block files are in
`raw-blocks.tar.xz` (27 files, `*.guest` and `*.vmmap`).

## 8. Run 7: Settings with no window after a boot

In run 6, twice, Settings opened right after `sys.boot_completed` got no window within 60 s: `run6/one-warmup.txt`,
and the console of the `five-c` run. Run 7 looked for the layer that dropped it. `spike/android/rt-window-loop.sh`
boots instances as run 6 did, each round on a fresh VM: `android` cold, `f2` to `f4` cold with the one before frozen
and the spare killed first, then `h5` handed the frozen spare. Each boot is `rt-boot.sh` with `rt-window-watch.py`
logging every change of `tug app windows`. On a miss the loop saves the window list, `dumpsys activity activities`,
`dumpsys window windows`, logcat, the two setup settings and the tugd and console logs before anything stops
(`miss-<round>-<name>/`, logcat and console log compressed with xz).

**Cause: Settings opened before the agent marked an image's first boot as set up.** An instance made from the golden
/data (section 3) is set up already. The first boot of an image has no template, so its /data starts empty, and the
agent set `device_provisioned` and `user_setup_complete` only after it saw `sys.boot_completed`. Settings opened in
that gap closes itself. Moving the template aside before each round makes every round's `android` such a boot:

| Loop (agent before the fix) | Boots | Misses |
|---|---|---|
| Template present (`template/`) | 35: 28 cold, 7 hand-outs | 0 |
| Template moved aside (`notemplate/`, `notemplate-b/`) | 22, of them 5 first boots | 3, all first boots |

All three misses have the same logcat: `am start` 108 to 157 ms after `sys.boot_completed`, then
`SettingsHomepageActivity: Device is not provisioned, exiting Settings` 6 to 10 ms later. Read after the 60 s, both
settings were 1. `one-warmup.txt` was such a boot: run 6 imported the images at 10:19:20 UTC, its first boot started
at about 10:22:26, and the template on the data disk is dated 10:22:36 (its /data) and 10:22:41 (the copy).
(`notemplate-b/` is a run meant for after the fix that still booted the old root disk; its first boot is counted
here.) Cold boot to Settings' window with the template: 10.28 to 10.81 s, median 10.48 s; hand-outs 0.42 to 0.45 s.

**Fix** (`guest/agent/android/spare.go`): the agent sets the two settings as soon as SettingsProvider answers,
retrying every 250 ms as it does for the boot, instead of after `sys.boot_completed`. The template copy still waits
5 s after the boot completes. After the fix:

| Loop (agent after the fix) | Boots | Misses |
|---|---|---|
| Template moved aside, the same five boots a round (`after-notemplate/`) | 30, of them 6 first boots | 0 |
| Template moved aside, only the first boot (`after-first/`, `rt-window-loop.sh 12 first`) | 12 first boots | 0 |

So 0 of 18 first boots missed, against 3 of 5 before. Start to Settings' window after the fix: first boots 10.37 to
11.03 s (median 10.67 s), all 36 cold boots 10.23 to 11.03 s, hand-outs 0.42 to 0.46 s. In `after-first` round 8 the
VM stood still for about 3 minutes (tugd then logged `guest clock set to the Mac's`); that round passed.

**`five-c` did not stop on a miss.** `five-c.txt` ends with f3's window at 11:36:56 UTC. tugd's log then has the dev
tugd shutting down at 11:37:00 (the spare, android, f2 and f3 closed in name order, 0.12 s apart, as the agent's
shutdown does), and at the next start, 11:38:22, the VM booted android, f2 and f3 again by itself, because a shutdown
keeps instances marked running. `nohup tugd &` leaves tugd in the script's process group, so stopping the script's
group stops tugd: run 7 did that once by accident, stopping a loop, and the dev tugd went with it. Whatever printed
"no window after 60 s" ran on that VM between 11:38:22 and 11:42:03, and nothing recorded it. One way the bench goes
wrong there was found: `rt-run6.sh`'s `fresh` stopped the instances only if tugd was already up, then deleted every
named instance's folder, so after a tugd stopped from outside it deleted the /data of running instances. Replayed
once (`harness/`): 2 of 2 boots never reached `sys.boot_completed` ("no boot after 180 s"). `fresh` now stops the
instances again after tugd starts. No earlier number moves: a miss aborts its run, and the rows in sections 6 and 7
come from runs that finished.

**Not a cause: the slot's old app session.** A cold boot usually lands in the slot of the spare killed 3 to 4 s
before, while that slot's app session is waiting out its 3 s with no client. In 29 of the 33 cold boots after a
killed spare the new Android joined that session, in 4 it got a new one; no miss either way. `rt-slot-reuse.sh`
aims at the hand-over by stepping the gap from 2.5 to 5.5 s in 0.25 s steps (`reuse/`, after the fix): 13 boots, 4
joined the old session, 9 got a new one, 0 misses. A new connection accepted by the ending session's compositor just
as it exits would still be lost; that window is milliseconds wide and was not hit.

**Seen, not fixed:** an instance frozen right after `am force-stop com.android.settings` can keep Settings' window in
`tug app windows`: 13 of the 33 frozen instances in the two loops before the fix did,
likely frozen before Android removed the surface (not traced). It only raised the count, so it caused no miss.
Whether a thaw removes it was not checked.

## Where this stopped, and what is next

Run 5 (2026-12-16) built the merged tree, checked the adb port step, and brought a frozen instance to 84 to 103 MB
inside the VM and 66 and 114 MB on the Mac (two paired runs) with the reclaim fix (`122973a`) and zstd (`8ad2ae1`).
Thaw is unchanged at 0.39 s. Run 6 (2026-12-16) found the extra cost of several frozen instances and removed most of it
(item 2). Open, in order:
1. The Mac's cost of a frozen instance is at the 100 MB target, not safely under: the two paired runs straddle it.
   What is left inside the VM is about 50 MB of kernel memory per instance (page tables, slab, kernel stacks), which
   zram cannot take, and about 50 MB in zram. Next cuts to try: fewer processes in a frozen instance (kill cached
   app processes before the freeze, so fewer page tables and stacks), and more paired runs to narrow the figure.
2. Answered in run 6 (section 7). The extra Mac cost of several frozen instances was freed guest pages parked on the
   kernel's per-CPU free lists, not pieces too small for free page reporting. With the lists held at the kernel's
   floor, one running and four frozen costs the Mac 118 to 129 MB per frozen instance (266 in run 5), against about
   104 MB each inside the VM. The 14 to 25 MB left over was not traced. Not done: more than five instances, and a VM
   with more CPUs than 4.
3. App open is 0.33 to 0.43 s for Settings' cold start, over the 300 ms target (run 4; not looked at in run 5).
4. The golden /data is keyed on `images/*.json`; a home that boots only from the DAX tree keys it on nothing. A fix
   (key on the tree's `system.manifest` and `vendor.manifest` when a JSON file is missing) is a few lines but needs a
   home with the tree to test, which this one does not have; not done.
5. The patched `services.jar` is a build output outside git, so a fresh checkout builds a rootfs without signature
   spoofing (availability 9) unless `guest/android/gms/build.sh` runs first. `guest/rootfs/build.sh` could refuse to
   build without it.

## Not covered

- LZ4 for zram: not built (zstd was, in run 5).
- A second Android user or work profile as the cheaper way to run one app twice (phase 1d's plan): not tried.
