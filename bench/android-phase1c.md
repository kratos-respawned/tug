# Android on Tug, phase 1c: memory on Tug's side

Branch `feat/android`, 2026-12-15. Plan: `research/android.md`, 2.7 and phase 1c. Same setup as phase 1a
(`bench/android-phase1a.md`): Waydroid 1.6.3 in a privileged container on the hand-started dev tugd
(`TUG_HOME=~/.tug-android`, 4 CPUs, 6 GiB, `TUG_NO_WINDOW_HOSTS=1`), LineageOS 20 `arm64_only`, every phase 1a
lever on (`guest/android/`). No window host was open. M4 Pro, first on battery (allowed by the user), later on
mains; load 2.5 to 7.2. Raw output in `bench/results/android-phase1c/`.

Units: `settle.sh` lines and the gate are in MiB. The Android tables use the Mac in MB (10^6 bytes) as phase 1a's
table did, so they compare with it directly.

## Item 1: compaction that gets stuck

### The stuck state (run, old agent)

`spike/android/settle.sh` samples every 15 s: the Mac's `hostMemoryBytes`, guest used (total minus available), page
cache, free memory in blocks under 128 KiB ("scattered", what compaction is for) and `compact_isolated`, which grows
when any compaction moves pages (the kernel's own compaction never ran: `compact_daemon_wake` and `compact_stall`
stayed 0, so every increase is the agent).

Booted with the images bind mounted from the Mac, as phase 1a steps 0 to 4 (`stuck-bind-boot.txt`):

| t after boot | Mac MiB | guest used | cache | scattered | compaction |
|---|---|---|---|---|---|
| 16 s | 1,706 | 772 | 628 | 289 | no |
| 65 s, agent's minute: cache reclaimed 674 to 499 | 1,673 | 772 | 499 | 401 | no |
| 81 to 113 s | 1,673 | 771 to 773 | 500 | 400 | no |
| 129 s, next minute | 1,298 | 773 | 444 | 62 | yes |

For at least two agent minutes 400 MiB lay scattered and the Mac paid 1,673 MiB against 1,273 of guest used plus
cache. The agent saw 401 MiB scattered and did not compact, so its `settled` mark was at least 337 MiB, set by a run
during the previous Android's teardown or this one's boot. It compacted only when the next reclaim pushed scattered
past that mark plus 64 MiB; a minute without more reclaim would have left it there. The other boots I sampled (images
on the data disk, Settings opened and force-stopped, `stuck-before.txt`) did not get stuck: there each quiet minute
reclaimed enough cache to push scattered over the mark.

### Fix (`4dfa575`)

`housekeeping.go` now also tracks guest used memory per minute; a minute where it moved less than 64 MiB is quiet in
memory. `memory.go`: compaction still runs when scattered exceeds a floor plus 64 MiB, but the floor is now what a run
could not move, and only a run in a minute quiet on disk, bind mounts and memory sets it, and only when that run moved
less than 64 MiB. A run during work keeps the old floor; a run that helped clears it. The floor starts at 0.
`memory_test.go` covers the four cases; breaking the quiet check fails it.

What a compaction costs (`compaction-cost-idle.txt`, `spike/android/compact-cost.py`, idle Android, run): 2.6 to 4.9 ms
of CPU and wall time, 47 to 50 MiB scattered before and after, so nothing to gain. A useless run every minute would be
0.008 percent of a core; the floor still stops that, so the cost of a wrong guess is small either way. The heavy case
(a run that moves a lot) was not timed on its own; at boot one run isolated 207,599 to 297,060 pages (0.8 to 1.1 GiB)
within one 16 s sample.

### After (run)

Images on the data disk, new agent (`after-datadisk-boot.txt`): a compaction in each of the first four agent minutes,
scattered 8 to 26 MiB from 49 s on, and from 162 s the Mac flat at 1,042 to 1,050 MiB with guest used 779 to 789 and
cache 186 to 249. The Mac stays above guest used by the page cache, which is item 2.

The bind-mounted boot, the one that got stuck, was not rerun with the new agent; I ran out of time for it. The fix is
shown by the unit test and the data disk boot, not by a rerun of the stuck case.

### Docker workload (run, one round each)

`bench/scripts/tug/fixc/load_run.sh` on the dev home, as `bench/fix-batch-c.md` ran it: the user's dev stack (a copy
of `memstack` in `bench/tmp/fixstack`, without rabbitmq, whose image exists only in the installed Tug), a fresh clone
of its Postgres data, pg_dumpall, pgbench, Kafka 10,000 messages, `docker build`, then 6 idle minutes. Before is
`build/variants/before-1c` (old agent, libkrun and tugd), after is this branch. tugd footprint MB, guest used and
cache MiB (`docker-before.txt`, `docker-after.txt`):

| | pgbench tps | load end | 1 min | 2 min | 3 min | settled (6 min) | guest used / cache settled |
|---|---|---|---|---|---|---|---|
| fix-batch-c, after, three runs | 6,071 to 7,947 | 2,640 to 3,356 | | 1,823 to 1,945 | 1,747 to 1,802 | 1,690 to 1,734 | 1,334 to 1,381 used |
| before 1c | 16,077 | 3,848 | 3,733 | 3,739 | 1,639 | 1,576 | 1,238 / 361 |
| after 1c | 15,880 | 3,912 | 3,797 | 3,794 | 1,841 | 1,763 | 1,336 / 424 |

- Both builds gave memory back between 2 and 3 minutes after the load, not at 75 to 90 s as in fix-batch-c. Since the
  old build did the same on this setup, I take that for the setup (another stack copy, another VM size, other tugds
  running beside it), not for this change; I did not look further.
- Settled, after is 187 MB above before: 98 MiB more guest used and 63 MiB more cache. Footprint minus used minus cache
  is about 0 in both, so no free memory was left unreturned; the difference is in what the guest kept. One round each,
  so I cannot tell a 60 MiB cache difference from noise. If it is real, it is `drop_caches` keeping something
  `memory.reclaim` used to take (memory.reclaim also shrinks slab and can take mapped pages; drop_caches does neither).
  This needs more rounds before the agent change goes to `integration/stable`.
- Against fix-batch-c's numbers: settled 1,576 and 1,763 against 1,690 to 1,734, a different stack and VM size.

## Item 2: Android's images out of guest RAM

### A bug first: DAX could not be read (fixed, `5297d71`)

Mapping or reading a file on the `frames` DAX share failed: `read()` returned 0 bytes, a mapped read took SIGBUS
(`bus error`), from any mount of the share, for files made on the Mac or in the guest. Writing first worked. With
libkrun's log turned on, each failure was `Error adding memory map: MemoryMap` from `add_mapping`: `setupmapping`
maps a range the guest only reads `PROT_READ`, and `hv_vm_map` refuses it. Asking HVF for a read-only stage-2
mapping of it failed the same way (tried, run). The compositor's canvases never hit this because it writes a canvas
before anything reads it. Patch 0026: a read-only range is a private, writable mapping of the file
(`MAP_PRIVATE`, `PROT_READ | PROT_WRITE`), whose pages are the file's clean pages in the Mac's cache until written,
and the guest writes a range only after asking for a writable mapping of it. After it, `dd` read 4 MiB, a mapped read
worked, and an append from the guest reached the Mac file.

### Accounting (run, `dax-accounting.txt`, `dax-wired.txt`)

A 512 MiB file of random bytes, mapped and every page read by `spike/android/dax-probe.py`, on an otherwise idle VM:

| | tugd footprint | guest Cached | guest Mapped |
|---|---|---|---|
| before | 454 MB | 130 MiB | 108 MiB |
| mapped and read through the DAX share | 459 MB | 138 MiB | 623 MiB |
| after unmapping | 461 MB | 138 MiB | 107 MiB |
| mapped and read through `/Users` (no DAX) | 976 MB | 651 MiB | 624 MiB |

So the file's pages are not in tugd's footprint (`footprint`, `vmmap --summary` agree) and not in the guest's page
cache; without DAX the same read costs both. The Mac's wired memory did not grow by 512 MiB while it was mapped (three
rounds, 4.15 to 4.47 GiB throughout, noisy), so the pages are ordinary file cache. Not tested: that macOS actually
evicts them under memory pressure while the guest has them mapped, and what the guest sees when it touches an evicted
page (it should fault it back in from disk).

Note for the agent: `/proc/meminfo`'s Mapped counts DAX-mapped pages though they are not page cache. The agent's
quiet-minute reclaim asked `memory.reclaim` for file cache minus Mapped, so with Android on the share it believed all
cache was mapped and dropped nothing (first tree run: cache flat at 417 MiB for 4 minutes). It now writes
`drop_caches=1` in quiet minutes, which drops what no process maps and leaves the rest (`4dfa575`).

### Android from the share (run)

- tugd adds the virtio-fs device `android` with a 4 GiB DAX window when `$TUG_HOME/android` exists (`9652da6`).
- `spike/android/tree.sh` loop mounts the two images in a container and copies them with `cp -a` onto that share
  (1.5 GB system, 226 MB vendor, 3.6 s). Mtimes are kept (`ls` in the guest shows the image's dates), so Android's
  package cache stays valid: boot took 10.8 to 11.7 s from session start, as in phase 1a. The Mac user owns every copy
  and a guest `chown` is not kept (patch 0013), so `tree-manifest.py` lists owner, group, mode and
  `security.capability` of each entry, and `tree-owners.py` writes them on the Mac as libkrun's
  `user.containers.override_stat` (`uid:gid:0mode`) and as `security.capability`. 4,794 entries: 4,670 `0:0`, 715
  `0:2000`, a few others; two files with capabilities, `run-as` and `simpleperf_app_runner`. Symlinks keep no owner
  (they show as the caller), which nothing checks.
- `spike/android/tree-mount.sh` (`TREE=1 run.sh`) mounts the share with `dax=always` in the Waydroid container and
  makes Waydroid bind the trees where it loop mounted the images; its overlays go on top as before.
- Android booted (`sys.boot_completed`), `adb install` of F-Droid printed Success, and Settings opened and was the
  resumed activity (`tree-boot.txt`).
- Mapping through Waydroid's overlayfs keeps DAX: a 175 MiB `webview.apk` mapped and read through the overlay left
  Cached unchanged.
- `run-as` fails with `setegid(AID_PACKAGE_INFO) failed: Operation not permitted`. The capability is there
  (`getxattr` returns `01000002c0000000...`, setuid and setgid), but Waydroid's LXC config sets
  `lxc.no_new_privs = 1`, under which the kernel grants no file capabilities. The same failure on a boot from the images
  (`compare-datadisk2.txt`), so it is Waydroid's, not the share's; phase 1b's own runtime decides `no_new_privs`.

### Memory against phase 1a step 5

Each cell: Mac MB / Android Used RAM MB / guest page cache MiB. Phase 1a step 5 is its table and raw folders; the
others are this phase's `measure.sh` runs (idle 100 s after boot, then compacted, then Settings open), after a 4 minute
`settle.sh`.

| Run | Idle | Idle, compacted | Settings open | Settings, compacted |
|---|---|---|---|---|
| Phase 1a step 5, images on the data disk | 1,324 / 458 / 216 | 1,301 / 505 / 425 | 1,393 / 750 / 474 | 1,416 / 714 / 295 |
| Data disk, fixed agent (`datadisk2`) | 1,224 / 518 / 341 | 1,274 / 521 / 308 | 1,385 / 746 / 379 | 1,413 / 748 / 340 |
| DAX tree, agent with Mapped-based reclaim (`tree`) | 1,385 / 567 / 417 | 1,396 / 569 / 418 | 1,523 / 788 / 470 | |
| DAX tree, fixed agent (`tree2`) | 1,109 / 580 / 189 | 1,150 / 582 / 191 | 1,253 / 780 / 237 | 1,268 / 781 / 238 |

- On the tree the guest's page cache is 189 MiB idle, against 308 to 425 for the images in the same phase and phase
  1a. An idle VM with the Waydroid container and no Android held 130 MiB (`dax-accounting.txt`, "before": Tug's own
  binaries and the container's), so Android's share of page cache went from 180 to 300 MiB to about 60 MiB, of which
  about 40 is Shmem (gralloc buffers in memfd), which is not file cache at all.
- The Mac: 1,109 to 1,150 MB idle, against 1,224 to 1,274 for the data disk in the same session and 1,301 to 1,324
  in phase 1a: 115 to 215 MB less. Above the empty VM's 502 MB that is about 610 to 650 MB for idle Android, against
  phase 1a's 800.
- Android's Used RAM is 60 MB higher on the tree (580 against 518). `dumpsys meminfo` counts the DAX-mapped file pages
  in process PSS like any mapped file; I did not break it down further. It is Android's view, not the Mac's.
- With Settings open the tree saves the Mac 130 to 145 MB against the data disk.
- The first tree run shows why the agent change was needed: with the old reclaim the cache stayed at 417 MiB and the
  Mac paid more than with the images.

## Gate

Plan gate: the Mac's cost of idle Android within 100 MB of the guest's own used memory, settled within 90 s, and the
page cache item gone.

- Settled: on the tree the Mac was flat at 1,052 to 1,056 MiB from 97 s after boot to 240 s (`compare-tree2.txt`;
  that run's guest columns read 0 because the probe container was stopped, fixed in `settle.sh` afterwards). With the
  images, flat from 162 s (`after-datadisk-boot.txt`).
- Within 100 MB: not met. Idle on the tree the Mac paid 1,058 MiB against 863 MiB guest used, 195 MiB apart, and the
  195 is the guest's page cache of 189 MiB. Of that about 130 MiB is there with no Android at all (Tug's and the
  container's mapped binaries, which every Docker workload has too) and about 40 MiB is Shmem.
- Page cache of the Android images: gone, as far as these numbers show (about 60 MiB left that is Android's, mostly
  Shmem).

What would close the rest: the 130 MiB of Tug's own mapped binaries could go the same way (the VM's root disk files
through DAX instead of `vda`), which is a Tug-wide change, not an Android one.

## Tug changes

- `4dfa575` agent: compaction floor only from a run in a quiet minute that could not help; `drop_caches` instead of
  `memory.reclaim` with a Mapped estimate in quiet minutes; tests.
- `5297d71` libkrun patch 0026: DAX ranges the guest only reads.
- `9652da6` tugd: the `android` DAX share.
- Spike scripts only (not Tug): `settle.sh`, `compact-cost.py`, `dax-probe.py`, `dax-account.sh`, `tree.sh`,
  `tree-manifest.py`, `tree-owners.py`, `tree-mount.sh`, `table.py`, `TREE=1` in `run.sh`, `RESULTS` in `measure.sh`.

## Not tested, and what went wrong

- The dev VM halted cleanly at 15:26 UTC in the middle of a data disk run (`tug-agent: halt: services stopped`), not
  by any command of mine. Other agents ran their own tugds (`~/.tug-android-rt`, `-gms`, `-gpu`) at the same time;
  I did not find who stopped it. That run's numbers are discarded and the run was repeated.
- The stuck bind-mounted boot was not rerun with the fixed agent.
- The Docker A/B is one round each; the 60 MiB cache difference is unresolved.
- macOS evicting DAX pages under memory pressure.
- Opening Settings through a window host, scrolling and typing on the tree: not done, no window host in this phase.
- The first tree run's idle-compact and Settings numbers had my diagnostic reads in the guest running during them
  (DAX reads, no page cache); the second run had none.
