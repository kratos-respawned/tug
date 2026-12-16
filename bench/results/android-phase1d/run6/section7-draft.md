## 7. Run 6: the freed memory the Mac kept was on per-CPU free lists

Run 5 found that with one running and four frozen instances the Mac paid about 410 MB more than the instances held.
Run 6 found where it sat. Linux keeps a short list of freed pages for each CPU (one per CPU and memory zone), so the
next allocation on that CPU does not take the zone's lock. Since Linux 6.7 the kernel sizes these lists itself and
grows them after a burst of frees, up to 93 MiB per CPU and zone in this VM. Freezing an instance (its memory goes
to zram) and killing a spare each free hundreds of MB at once, so the lists grew to about 190 MiB on 4 CPUs and stayed
there. A page on such a list is not free as far as the buddy allocator, `MemFree` or free page reporting can tell: it
never merges with its free neighbours, so the 128 KiB block around it is never reported and the Mac keeps all of it.
Capping the lists at the kernel's own floor of 4 x batch (252 pages, 1 MiB per CPU and zone) took the Mac's cost of
one running and four frozen from 2,105 to 2,277 MB down to TBD, and one idle instance from 1,226 to 1,308 MB down to
1,140 to 1,149 MB. Thaw and hand-out stay under 0.5 s. The change is one setting on the kernel command line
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
  Normal), against 37 MiB in Normal on a one-idle VM. The kernel's limits were `high_min` 3,215 and `high_max`
  23,755 pages per CPU and zone. Writing 10000 to `/proc/sys/vm/percpu_pagelist_high_fraction` at run time cut
  them to 6 MiB within 16 s; `MemFree` rose 185 MB and the Mac went from 2,061 to 1,703 MB in 50 s, 358 MB. The
  map then showed 50 / 26 / 78 MB held beyond used, the level of one idle instance, and smaller blocks would have
  returned at most 87 MB more.

So the 410 MB was mostly free pages parked on per-CPU lists and the free memory around them. The lists also explain
part of run 5's `MemFree` drop: pages on them are not counted as free.

**The change** (`Sources/tugd/Machine.swift`): `sysctl.vm.percpu_pagelist_high_fraction=10000` on the kernel
command line. With a fraction set, the kernel sizes each list as the zone's pages over the fraction and the CPUs,
and never below 4 x batch, the size lists had before Linux 5.14; 10000 lands on that floor for any VM Tug makes. In
the VM: `percpu_pagelist_high_fraction` reads 10000, `high` 252 pages, lists 1.6 and 2.6 MiB.

**After, fresh VM per row:**

| Setup | Mac | Held beyond used | Load, free |
|---|---|---|---|
| One idle (`one-c.txt`) | 1,140 MB | 77 / 0 / 49 MB | 2.39, 62 % |
| One idle (`one-d.txt`) | 1,149 MB | 83 / 0 / 46 MB | 3.03, 51 % |
| One running, four frozen (`five-c.txt`) | TBD | TBD | TBD |
| One running, four frozen (`five-d.txt`) | 1,655 MB | 77 / 0 / 62 MB | 4.58, 54 % |
| The same, each frozen instance a handed-out spare (`handout-after.txt`) | 1,619 MB | 79 / 1 / 65 MB | 4.21, 57 % |

TBD per frozen.
