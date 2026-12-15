# Android phase 1d: extra instances like browser tabs

Branch `feat/android-runtime`, 2026-12-15. Plan: `research/android.md`, 2.8 and phase 1d. Same dev tugd as phase 1b
(`TUG_HOME=~/.tug-android-rt`, 4 CPUs, 5,120 MiB), on an M4 Pro shared with two other dev VMs, so the load average
and the Mac's free memory sit next to each number. Raw output in `bench/results/android-phase1d/`, the full series
in `run3/`. Scripts: `spike/android/rt-phase1d.sh` (the series), `rt-mac-sample.sh` (tugd's footprint, vmmap's
swapped column and the Mac's compressor), `rt-ksm-watch.sh` (KSM every 10 s), and phase 1b's `rt-boot.sh` and
`rt-mem.sh`. "Mac" is Tug's `hostMemoryBytes` after 100 s idle and one compaction, as in phase 1b.

Every number below comes from a run unless it says otherwise.

## Result against the targets

| | Phase 1b | Phase 1d | Target |
|---|---|---|---|
| One idle Android on the Mac | 1,262 to 1,383 MB | 1,078 to 1,096 MB | |
| Extra instance, frozen | 230 to 350 MB | 51 MB (run 1), 105 MB (run 3) | 100 MB |
| Extra instance, idle | 420 to 540 MB | not measured (run stopped) | |
| New instance to its first window | 10.2 to 10.4 s (cold boot) | not measured (run stopped); 10.96 s from the golden /data | under 1 s |
| Thaw to a window | 0.61 s (not compressed) | not measured with zram (run stopped) | |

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

LZO's ratio is not poor, so the kernel was not rebuilt with zstd. zstd would shrink the 59 MB further, by my
estimate to 45 to 50 MB; not measured.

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

Thaw from zram to a window was not measured: the series was stopped for the night before that step. The only
thaw evidence is the adb run in section 5, where an install right after a thaw took 18 s.

## 2. More merging

Built: `dalvik.vm.extra-opts=-Xnorelocate` in `guest/android/props`, and ksmd at 1,000 pages per 20 ms for a minute
after an instance boots or thaws, then back to 100 (`merging.go`).

Measured with `-Xnorelocate` only (`run3/ksm-watch-*.txt`); the run without it was the last step of the series
and did not run, so the with-and-without comparison is still open.
- One instance plus a spare booting behind it: KSM's profit reached 324 to 337 MB 40 to 50 s after start and stayed.
- Two instances (android, gold1) plus a frozen spare: 690 MB at 40 s, 797 MB at 70 s, 772 MB settled. Phase 1b,
  relocating and at the slow pace, had 184 MB with two once settled and 52 MB with three after 3 minutes. The numbers
  are not like for like (the spare and zero pages count too), so the share that `-Xnorelocate` itself gives is
  not known.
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

## 4. Frozen spare

Built (`spare.go`, tests in `spare_test.go`): after the first `tug android start` in a VM's life, the agent boots a
spare (`.spare`, a name no user can give, hidden from `list`) behind the user's instance, then freezes and
compresses it. `tug android start <new name>` takes it over: the folder is renamed, the slot (address, adb port)
comes with it, and the next spare boots. What runs (cgroup, runc container, network namespace, runtime folder) is now
named by slot instead of name, so a hand-out renames nothing that runs.

Seen working: the spare boots, makes the template, freezes, and the Mac cost above is that spare's. Not measured:
start to first window from a spare. The only hand-out timing taken was invalid (a shell bug, fixed before commit,
sent `getprop` to slot 0) and is not reported.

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

Found instead: `tug android start` of an instance that cold-boots waits 10 s in `adb connect` (`run3/boot-golden-data.txt`, "failed to connect"), because adbd is not up yet; the device then
stays unlisted until the next `adb connect`. From a spare adbd is already up.

## Where this stopped, and what is next

Stopped on 2026-12-15 for the night, in the middle of `rt-phase1d.sh`'s run 3. Final: section 1 (macOS does not
compress, LZO ratio, frozen cost 51 to 105 MB), section 3's boot time and disk use, section 5. Next, in order:
1. Rerun `spike/android/rt-phase1d.sh` from the two-instance step: idle cost of an extra instance, start to first
   window from a spare, thaw from zram to a window, and KSM without `-Xnorelocate`.
2. Get the frozen cost safely under 100 MB: zstd for zram (a kernel rebuild), and find what the 21 MB of anonymous
   pages the reclaim leaves are.
3. `tug android start` waits 10 s in `adb connect` on a cold boot and then leaves the device unlisted.

## Not covered

- zstd or LZ4 for zram: not built, LZO's 4.2 to 1 did not call for it.
- A second Android user or work profile as the cheaper way to run one app twice (phase 1d's plan): not tried.
- Five instances: the brief capped runs at three at once.
