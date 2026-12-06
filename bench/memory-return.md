# Memory return (2026-12-06)

Branch `fix/memory-return`. M4 Pro, 24 GB, macOS 27.0.1. The question: after real work Tug keeps much more of the Mac's memory than the guest uses, and OrbStack does not. Why, and fix it.

All runs here use a second tugd started by hand from this worktree with `TUG_HOME=~/.tug-memory` (own state folder, Docker socket, subnet 192.168.245.0/24), a clone of the installed engine's `data.img`, and the user's stack from `bench/tmp/memstack/compose.yaml` (same images and settings, host ports moved to 3xxxx, a clone of the trial Postgres data). The installed Tug and `~/.tug` were not touched. Scripts are in `bench/scripts/tug/mem/` and `bench/scripts/hvmem/`. Raw output is in `bench/tmp/mem/` (not committed).

## 1. What the Mac charges, and whether it is real

### The probe

`bench/scripts/hvmem/hvmem.c` is a 200 line Hypervisor.framework program: 1 GiB of guest RAM, one vCPU, a guest loop that writes or reads one byte per 4 KiB page of a 512 MiB range. After each step it prints the process's `phys_footprint` (the number Activity Monitor shows in its Memory column) from `task_info(TASK_VM_INFO)`.

```
clang -O1 -o bench/tmp/hvmem/hvmem bench/scripts/hvmem/hvmem.c -framework Hypervisor
codesign --force --sign - --entitlements tugd.entitlements bench/tmp/hvmem/hvmem
bench/tmp/hvmem/hvmem <backing> <step> ...
```

### Result: macOS counts a guest page once per address space that maps it

`hvmem anon guest-write host-read`:

| Step | Footprint MB | Change |
|---|---|---|
| start | 2 | |
| guest writes 512 MiB | 514 | +512 |
| the process reads the same 512 MiB through its own mapping | 1027 | +512 |

The second 512 MiB is not memory. The pages exist once. macOS keeps the footprint per page table entry: the guest's page table (stage 2) and the process's own page table each add the page. `pread()` into guest memory does the same as a read (`host-pread`: +512). So every guest page that libkrun's disk, network or file sharing code has read or written is charged twice for as long as both mappings exist, and they exist until the block is given back.

Docker documents the same effect for Docker Desktop ("Activity Monitor reports that Docker is using twice the amount of memory it's actually using. This is due to a bug in macOS").

### What removes the second count

| Backing of guest RAM | Guest writes | Process reads the same pages |
|---|---|---|
| `mmap(MAP_PRIVATE\|MAP_ANON)`, what libkrun does | +512 | +512 |
| `mmap(MAP_SHARED\|MAP_ANON)` | +512 | +512 |
| named memory entry (`mach_make_memory_entry_64(MAP_MEM_NAMED_CREATE)`) | +512 | +512 |
| memory entry with an owner (`MAP_MEM_LEDGER_TAGGED`, `mach_memory_entry_ownership`) | +512 | +0 |
| purgeable, never made volatile (`mach_vm_allocate(VM_FLAGS_PURGABLE)`) | +512 | +0 |

macOS charges an owned or purgeable object to its owner once per page, whatever maps it. `mprotect(PROT_NONE)` then `mprotect(PROT_READ|PROT_WRITE)` on the process's own view also drops the second count (-512) without touching the guest's pages, but a device thread reading guest memory in that window would crash, so it is not usable.

### What gives pages back

With the range written by the guest (`hvmem <backing> guest-write <release> ...`):

| Release | Footprint | Pages really freed |
|---|---|---|
| `madvise(MADV_FREE)` while mapped in the guest, any backing | unchanged | no |
| `madvise(MADV_FREE_REUSABLE)` while mapped in the guest, any backing | unchanged | no |
| `hv_vm_unmap` only | -512 for plain memory, unchanged for owned or purgeable | no: the guest reads its old data after `hv_vm_map` |
| `hv_vm_unmap`, `MADV_FREE_REUSABLE`, `hv_vm_map`, guest reads | stays down, 512 shown as "reusable" | no: resident size is back to 518 MB. The pages are in use by the guest and hidden from the footprint |
| replace a whole block with a fresh mapping (libkrun's way: `hv_vm_unmap`, map fresh memory, `hv_vm_map`) | -512 (-1025 if double counted) | yes |
| purgeable block set to `VM_PURGABLE_EMPTY` then `VM_PURGABLE_NONVOLATILE`, no unmap | -512 | yes, the guest reads zeroes |

So libkrun does not use `MADV_FREE` for what it gives back (it would not work here), it replaces whole blocks, and that really frees the pages. `MADV_FREE` is only its fallback for reports that are not whole blocks, and with `page_reporting_order=7` there are none. A block is the unit: pages come back only when the VM object they live in goes away.

Cost of the block size, 512 MiB replaced: 0.018 to 0.029 s in 512 KiB blocks (1024 blocks), 0.115 s in 16 KiB blocks (32768 blocks). Mapping 1 GiB into the guest: 0.001 s in 512 KiB blocks, 0.036 s in 16 KiB blocks.

The same call that gives pages back to a normal process misreports them under a guest. `hvmem anon guest-write host-read free-reusable guest-write-again reuse`:

| Step | Footprint MB | Pages in the object |
|---|---|---|
| guest writes, process reads | 1027 | 512 resident, dirty |
| `MADV_FREE_REUSABLE` | 3 | 512 resident, marked reusable. Nothing is freed until macOS needs memory |
| guest writes every page again | 3 | 512 resident, dirty, in use by the guest |
| `MADV_FREE_REUSE` | 1027 | |

A VM monitor that marks reported pages reusable and is not told when the guest takes them back shows a footprint below what it really holds. Tug does not do this.

Kernel cost of small blocks (`bench/tmp/hvmem/objcost`, 8 GiB cut into purgeable blocks, system wired memory before and after): about 300 bytes per block. 512 KiB blocks: 16,384 blocks, 5 MB, 0.013 s to set up. 128 KiB: 65,536 blocks, 19 MB, 0.041 s. 64 KiB: 131,072, 38 MB, 0.081 s. 16 KiB: 524,288, 150 MB, 0.27 s.

### On the real stack: footprint against what the Mac gets back

`bash bench/scripts/tug/mem/load_idle.sh <out> 10 15` (fresh boot, stack up, the trial's load, samples every 15 s), then `bash bench/scripts/tug/mem/stop_cost.sh` (vm_stat before and after `tug stop`). Build before any change (commit a105a7e plus the `TUG_HOME` override), 4 CPUs, 8 GiB, run `base-run1`:

| | MB |
|---|---|
| Footprint, idle 2 to 12 minutes after load | 3244 to 3257 |
| Guest used (MemTotal - MemAvailable) | 1381 to 1421 |
| Guest page cache, of it mapped by processes or shared memory | 350 to 480, 260 + 143 |
| Guest free in pieces under 512 KiB | 297 to 446 |
| Footprint just before stop (after one manual compaction) | 2948 |
| Anonymous pages in memory on the whole Mac, before and after stop | 10652 to 9083, 1569 less |
| Compressor, before and after stop | 2118 to 1991, 127 less |
| Free pages on the Mac, before and after stop | 226 to 1949, 1723 more |

The VM held about 1.7 GB of real memory (1569 resident and 127 in the compressor) while its footprint said 2.95 GB. The 1.25 GB between them is the second count. Two other VMs were running on the Mac, so the system numbers carry some noise, but the size agrees with the probe and with the next run.

The honest number is the memory that exists: guest pages in memory or in the compressor, counted once, plus tugd's own. After the libkrun change below the footprint is that number, so `tug status` and Activity Monitor both show it.

Is the second count harmful? No. macOS decides what to compress or swap by page age, not by a process's footprint, and it has no footprint limit for a normal Mac process. It costs nothing but it is what the user sees, and "out of application memory" lists processes by it.

## 2. How libkrun moves data into guest memory

- Disk: `src/devices/src/virtio/block` reads and writes guest memory through the VMM's own mapping (`pread`/`pwrite` by the imago crate on the image file). Tug opens the image without direct I/O (`krun_add_disk3(..., direct_io=false, ...)`), so macOS keeps its own cached copy of every block the guest reads or writes. That copy is file cache: macOS drops it first under pressure and it is not in tugd's footprint. It is why a guest read after the guest dropped its own cache is fast (batch A: 2 GB in 0.13 s). With direct I/O imago would set `F_NOCACHE`.
- `diskFlush: fsync` is `fsync()` on the image at a guest flush, `none` skips it. Neither changes memory.
- virtio-fs and the network copy through the same mapping.
- Guest RAM: one `mmap(MAP_PRIVATE|MAP_ANON)` region, then (free page reporting mode "replace", which Tug uses) one fresh `mmap` per 512 KiB block over it, so every block is its own VM object. The whole region is mapped into the guest with `hv_vm_map`.
- A free page report of whole blocks: `hv_vm_unmap` the range, map fresh memory over each block, `hv_vm_map` again. The old objects die and their pages are freed at once. This is real and immediate, not `MADV_FREE`.
- Nothing ever removes the VMM's own page table entries for a block that stays, so the second count stays until the block is given back.

## 3. Where the guest's free memory sits

Baseline build, stack idle 12 minutes after the load, `bench/scripts/tug/mem/blocks.py <order>` run in a privileged container (it reads `/proc/kpageflags` and sorts every block of the given size into whole free, partly free with only movable pages, and partly free with kernel pages):

```
docker run --rm --privileged --pid=host -v bench/scripts/tug/mem:/s:ro python:3.12-slim python3 /s/blocks.py 7
```

Guest then: 6364 MB free, 1001 MB anonymous, 465 MB file pages, 49 MB slab, 11 MB page tables, 249 MB reserved at boot. Free memory by order from `/proc/buddyinfo`, MB: 2, 32, 69, 69, 60, 67, 52 (orders 0 to 6), 96, 73, 210, 5672 (orders 7 to 10).

Free memory that cannot go back, by the size of block the Mac can take, before and after one `echo 1 > /proc/sys/vm/compact_memory`:

| Block | Lost before compaction, MB (blocks with only movable pages + blocks with kernel pages) | Lost after compaction |
|---|---|---|
| 512 KiB (order 7), what Tug used | 313 (193 + 120) | 170 (52 + 118) |
| 256 KiB | 235 (152 + 83) | 101 (29 + 72) |
| 128 KiB (order 5) | 167 (123 + 44) | 73 (19 + 54) |
| 64 KiB | 128 (108 + 20) | 53 (16 + 37) |
| 16 KiB (order 2), the Mac's page size, what OrbStack uses | 3 | 11 |

The compaction took 0.057 s, moved about 50,000 pages, and the footprint fell from 3248 to 2997 MB within 20 s. Only 70 MB of kernel pages (slab 38, page tables 10, other 22) pin the 787 blocks that compaction cannot clear at 512 KiB.

So:
- Compaction is cheap and recovers the movable part. The agent did not run it here: it compacted once in the middle of the load, when it could not help, and then waited for another 256 MB to scatter.
- A smaller block recovers most of the rest. 128 KiB after compaction loses 73 MB where 512 KiB loses 170 MB. Each block costs the Mac's kernel about 300 bytes, so 128 KiB blocks cost 19 MB for 8 GiB and 16 KiB blocks would cost 150 MB, more than they recover.
- 16 KiB without separate objects is what OrbStack appears to do. On macOS the only call that releases single pages inside an object is `MADV_FREE_REUSABLE`, which under a guest frees nothing until the Mac is short and then misreports the pages when the guest reuses them (section 1). Not used.
- A classic balloon would not help: it takes single 4 KiB guest pages, and the Mac can only free whole 16 KiB pages, so it has the same limit as reporting at order 2 and needs the same per page release.

## 5. What OrbStack does, as measured

OrbStack 2.2.5, guest kernel 7.2.12-orbstack, 12 CPUs, 12 GiB. Read with `docker --context orbstack run --rm --privileged --pid=host alpine ...` (only `/proc` and `/sys`), and `vmmap --summary` on its helper. Nothing was extracted from its binaries.

Guest settings that matter for memory:

| Setting | OrbStack | Tug before |
|---|---|---|
| `page_reporting_order` | 2 (16 KiB, one Mac page) | 7 (512 KiB) |
| `/sys/module/page_reporting/parameters/compact` | `Y`. Not in mainline Linux, so a patch of theirs | not present |
| Kernel command line | `slab_min_order=2 swiotlb=noforce cgroup.memory=nokmem,nosocket workqueue.power_efficient=1 ...` | none of these |
| Anonymous memory | `transparent_hugepage/hugepages-16kB/enabled = always`, so it is allocated and freed in 16 KiB pieces | 4 KiB pages |
| `/sys/kernel/mm/lru_gen/enabled` | 1 | not built |
| `vm.compaction_proactiveness`, `vm.watermark_boost_factor` | 0, 0 | 20, 15000 |
| `vm.swappiness`, swap | 20, 13 GB of swap | 60, none |
| `vm.min_free_kbytes` | 45056 | kernel default |

Its guest, idle with one build container: free memory by order had 91 and 87 blocks at orders 0 and 1 (0.7 MB) and everything else at order 2 and up. The guest is tuned so that almost nothing is allocated in pieces smaller than a Mac page, and it reports at exactly that size.

Its helper process (`vmmap --summary`): guest RAM is 14.0 GB of address space in 3073 regions of about 4 MiB (`App-Specific Tag 11`), of which 2.9 MB is resident in the helper's own page table while the footprint is 1.0 GB. So the helper's own mapping of guest memory stays empty: whatever its devices touch does not stay mapped, and there is no second count. Tug's `vmmap` showed 1.1 to 1.3 GB resident there.

### The same load on OrbStack

`ENGINE=orbstack_env bash bench/scripts/tug/mem/load_idle.sh bench/tmp/mem/orbstack-run1.txt 20 15`: a throwaway copy of the stack as compose project `tugbench-memstack` (ports 4xxxx, a third clone of the Postgres data), the same load, the helper's footprint from `proc_pid_rusage`. Other agents' build containers were running in the same OrbStack VM, so its numbers include them (they show as jumps in guest used). pgbench 13,423 tps.

| | Footprint MB | Guest used MB | Guest cache MB |
|---|---|---|---|
| stack up | 2581 | 1457 | |
| load done | 3302 | 1651 | 1105 |
| 45 s | 2526 | 1630 | 654 |
| 2 min | 2415 | 1591 | 440 |
| 5 min | 2248 | 1610 | 338 |
| 6.5 min | 2221 | 1594 | 299 |
| 19.5 min | 2149 | 1612 | 326 |

Footprint minus guest used settles at 0.54 to 0.65 GB on a 12 GiB guest. Its page cache falls in steps every 30 to 60 s (1122, 574, 361 MB in the first 76 s), so OrbStack also drops cold cache on a timer. When another agent's build pushed guest used to 3568 MB the footprint was 5304 MB, and 30 s after the build ended it was 3855 MB and falling.

### Fill 3 GiB, free it, fill it again

`[ENGINE=orbstack_env] bash bench/scripts/tug/mem/alloc_twice.sh <out>`: a container writes 3 GiB into a tmpfs, deletes it after 20 s, and repeats after 60 s. Every 2 s: the VM process's footprint and the whole Mac's anonymous pages and free pages from `vm_stat`.

OrbStack (`bench/tmp/mem/orbstack-alloc.txt`):

| | Footprint MB | Mac anonymous pages MB | Mac free MB |
|---|---|---|---|
| before | 2269 | 12086 | 481 |
| first fill | 5383 | 12624 | 95 |
| 4 s after the delete | 2261 | 12554 | 117 |
| 55 s after the delete | 2181 | 12473 | 162 |
| second fill | 5243 | 12379 | 106 |
| 8 s after the second delete | 2183 | 11798 | 533 |

OrbStack's footprint drops 3.1 GB within 4 s of the delete, and rises by the same 3.1 GB on the second fill, so its footprint is honest about reuse. But the Mac's anonymous page count barely moves when the footprint drops (12554 after against 12624 before), and it does not grow on the second fill. The pages are still in memory after the "return": OrbStack marks them as free for macOS to take when it needs memory, and the guest gets the same pages back if it asks first. Their blog says the same: memory "can be released when other apps need memory". During this test the Mac was short (95 to 480 MB free) and it grew its compressor by 480 MB rather than take all of those pages at once.

Tug with the fixes (`bench/tmp/mem/c128-alloc.txt`, 4 CPU, 8 GiB):

| | Footprint MB | Mac anonymous pages MB | Mac free MB |
|---|---|---|---|
| before | 1773 | 9859 | 1001 |
| first fill | 4861 | 10682 | 1030 |
| 9 s after the delete | 2100 | 10112 | 1610 |
| 13 s after the delete | 1781 | 9919 | 1528 |
| second fill | 4778 | 11571 | 138 |
| 8 s after the second delete | 2567 | 9955 | 2227 |
| 12 s after the second delete | 1758 | 9850 | 2318 |

Tug needs about 12 s for 3 GiB where OrbStack needs 4 s, because Linux reports a sixteenth of each free list every 2 s. But the Mac's free pages rise by 1.5 to 2.2 GB at once and its anonymous pages fall, so the memory is free for other programs before macOS has to ask for it.

## 4. The steps, one at a time

All on the dev stack, 4 CPU and 8 GiB, the same load (`load_idle.sh`), footprint of `tugd` in MB. Guest used was 1380 to 1430 MB in every run once idle.

| Idle after load | Before | Purgeable blocks | and the agent fixes | and 128 KiB blocks, no bounce buffer |
|---|---|---|---|---|
| 0 | 3408 | 2436 | 2432 | 2289 |
| 2 min | 3248 | 2300 | 2414 | 2141 |
| 5 min | 3249 | 2305 | 2084 | 1762 |
| 10 min | 3244 | 2301 | 2009 | 1740 |
| footprint minus guest used at 10 min | 1860 | 895 | 613 | 336 |

Files: `bench/tmp/mem/base-run1.txt`, `purgeable-run1.txt`, `agent-run1.txt`, `c128-run1.txt`.

What each step took away:

1. Purgeable blocks (libkrun patch 0015): 0.95 GB. This was never memory the Mac lacked, only the second count.
2. Agent fixes: 0.29 GB. The compaction that never ran again, and the cache hand-back that never found enough.
3. 128 KiB blocks, order 5, no bounce buffer: 0.27 GB. Pieces between 128 and 512 KiB now go back, and the guest does not touch 64 MiB at boot.

In the last two columns the drop came at the first quiet minute, 2.5 minutes in, because the agent compacted only then. The final agent compacts in any minute once 64 MB more has scattered than the last compaction left, so the drop comes in the first minute after the load. Section 6 has that run.

What is left of the 336 MB at 10 minutes: 191 MB the kernel reserves at boot (the page array for 8 GiB is 128 MB, the kernel image 29 MB), about 45 MB for `tugd` itself (malloc, stacks, page tables), about 75 MB of free memory in pieces under 128 KiB, and the rest is page cache Linux has read since the last hand-back.

Stopping the VM after this run (and after a re-warm that grew it to 4406 MB): free pages +4372 MB, anonymous pages -3607 MB, compressor -676 MB of pages. The footprint and what the Mac gets back now agree.

### Page cache and slab

The agent's rule is unchanged in kind. Once a minute it asks the kernel to reclaim the inactive file list, pages nothing has touched since they were read. After a minute with little disk activity it asks for all file cache that no process maps. It never drops dentries and inodes outright; `memory.reclaim` shrinks slab in proportion, and slab was 51 to 74 MB in every run. Postgres's shared buffers, anonymous memory and mapped files stay.

The bug was in the quiet rule: it took `Mapped` and `Shmem` off the file cache, but `Mapped` already counts mapped shared memory, and Postgres's shared buffers are both. The result was under the 64 MB threshold on this stack every time, so the rule never ran.

Why not keep the cache: the guest has no memory pressure, so Linux would keep every page it ever read (1.1 GB after this load, and it grows with every build). The Mac caches the disk image and the bind mounted files itself, so a page the guest dropped comes back from the Mac's memory, not from the SSD. The cost is in "What the next burst costs" below.

MGLRU (which OrbStack turns on) would pick cold pages better than the two-list rule, but it needs a kernel rebuild and the lists are not what holds memory here: after the fixes the cache is 330 to 375 MB at idle, of which 220 to 230 MB is mapped.

### Upstream reports of the double count

libkrun issues #938 ("anonymous guest RAM is counted twice in phys_footprint after host and guest access") and #947 ("a VM's phys_footprint counts guest pages written by the VMM twice") describe the same thing, each with its own small Hypervisor.framework program. Both are open with no fix. #938 found that memory from `hv_vm_allocate()` is counted once; this work found the same for purgeable and for owned memory entries, and uses purgeable blocks because a block must be replaceable one at a time.

## The fixes

| Change | Where | Kind |
|---|---|---|
| Guest RAM blocks are purgeable objects, so each page counts once | `vendor/libkrun/patches/0015-memory-count-guest-pages-once.patch` | fix for a bug in upstream libkrun |
| Blocks of 128 KiB instead of 512 KiB, and the upstream tests that named 2 MiB | `vendor/libkrun/patches/0012-balloon-smaller-reclaim-blocks.patch` | Tug tuning |
| Guest reports free memory from order 5, boots with `swiotlb=noforce` | `Sources/tugd/Machine.swift` | Tug tuning |
| Agent compacts whenever 64 MB more has scattered, fixed quiet rule, reads the order from the kernel | `guest/agent/cmd/tug-agent/memory.go` | Tug bug fix |
| `TUG_HOME` runs a second VM next to the installed one | `Sources/TugCore/Paths.swift`, `Sources/tugd/DockerSocket.swift` | development |

No setting was added. `tug status` already printed `tugd`'s `phys_footprint`; with patch 0015 that number is what the VM holds.

Not done, and why:

- 16 KiB blocks (order 2, what OrbStack reports). XNU needs about 300 bytes of its own memory per block, 150 MB for 8 GiB, which is more than the 75 MB of small pieces it would recover. OrbStack avoids this cost because it does not replace blocks, it marks ranges as free for macOS to take later.
- Marking ranges instead of replacing them (`MADV_FREE_REUSABLE`). Under Hypervisor.framework it has no effect on pages the process has not touched itself, and where it works the pages stay in memory until macOS is short. Replacing a block frees it at once.
- A classic balloon. It only moves free memory, and free page reporting already finds it.
- A faster report. Linux reports a sixteenth of each free list every 2 s, so 3 GiB takes about 12 s. Both numbers are constants in `mm/page_reporting.c`; changing them means a kernel patch, and 12 s is far inside the 2 to 3 minute target.

## Costs

All on 4 CPU and 8 GiB, before build (branch point) and final build in turn on the same state folder. The Mac was busy with other VMs the whole time, so both columns are slower than a quiet Mac.

| | Before | After |
|---|---|---|
| Container start, `docker run --rm alpine true`, median of 40, three rounds | 0.128, 0.112, 0.104 s | 0.121, 0.103, 0.102 s |
| VM boot ("VM ready in") | 0.27, 0.27 s | 0.25, 0.26, 0.27 s |
| Footprint after boot, no containers | 747 MB | 505 MB |
| `bind_bench.sh` npm ci, median of 3, per round | 8.96, 8.14, 7.80 s | 8.37, 8.11 s |
| `bind_bench.sh` find, fastest of 3 | 0.215, 0.206, 0.213 s | 0.208, 0.211 s |
| `bind_bench.sh` tar, median of 3 | 2.09, 2.21, 3.01 s | 2.22, 2.42 s |
| pgbench on a volume (`07_postgres.sh`, 8 clients, 30 s) | 13743, 14328, 14701, 14051, 14067, 14422 tps | 15273, 14130, 14720, 14327 tps |
| Idle CPU of `tugd` with the stack up, minutes 5 to 13 | 6.0% of a core | 5.1% of a core |

One more round of the final build ran while another VM was under load and is left out (npm 9.07 s, tar 3.60 s, 7421 tps). Files: `bench/tmp/mem/costs.txt`, `costs-round3.txt`, and container start from `bench/scripts/tug/mem/start_latency.sh`.

Nothing got slower beyond the spread between rounds. The idle CPU is almost all the stack's own (Kafka, RabbitMQ, Postgres); the agent wakes once a minute and a compaction took 0.06 s.

### Data survives the hand-back

On the final build: a container holds 1 GiB of random data in a tmpfs, then six times another container fills 4 GiB of tmpfs and exits. After every cycle the SHA-256 of the kept file was the same, the footprint was 1463 to 1558 MB (the kept 1 GiB plus the idle VM), and the guest's kernel log had no error.

## 6. Hours of idle

The stack, loaded once, then left alone for 160 minutes. Before build and final build side by side in two VMs (4 CPU, 8 GiB each), sampled every minute (`bench/tmp/mem/before-long.txt`, `final-long.txt`). OrbStack's copy of the stack idled in the same hours (12 CPU, 12 GiB guest, `orbstack-long.txt`); other agents ran builds in that VM from 15:10 on, so its later rows are not clean.

| Idle after load | Before: footprint / guest used | After: footprint / guest used | OrbStack: footprint / guest used |
|---|---|---|---|
| 2 min | 2900 / 1458 | 1851 / 1439 | 2415 / 1591 |
| 10 min | 2974 / 1447 | 1786 / 1421 | 2373 to 2606 / 1600 |
| 30 min | 3096 / 1471 | 1768 / 1437 | |
| 60 min | 3390 / 1636 | 1866 / 1513 | 2351 / 1702 |
| 90 min | 3504 / 1640 | 1833 / 1526 | 2299 / 1757 |
| 120 min | 3571 / 1642 | 1932 / 1574 | 2479 / 1765 |
| 150 min | 3782 / 1808 | 1905 / 1586 | 2884 / 1892 (builds running) |
| 160 min | 3799 / 1783 | 1932 / 1617 | |
| footprint minus guest used, 10 min and 160 min | 1527 and 2016 | 365 and 315 | 650 to 1000 |

The containers themselves grow while idle (guest used +200 to +330 MB in 160 minutes in both VMs; Kafka and RabbitMQ). Before, the footprint grew 500 MB more than that. After, the footprint follows guest used and the gap does not grow.

Idle CPU of `tugd` from minute 10 to minute 160: before 4.6% of a core, after 4.8%. In those 150 minutes the guest moved 575,000 pages in compactions.

### What the next burst costs

`rewarm.sh` right after the 160 idle minutes, each step twice in a row:

| | Before | After |
|---|---|---|
| `pg_dumpall` of every database, first / second | 5.9 / 2.2 s | 6.1 / 2.5 s |
| `npm ci` on a bind mount, first / second | 12.4 / 11.9 s | 13.5 / 11.5 s |
| fill 2 GiB of fresh memory, first / second | 0.57 / 0.61 s | 0.57 / 0.59 s |

Both VMs ran these within minutes of each other on a Mac that was compressing memory, so the absolute times are slow. The first dump after idle is 3.7 s slower than the second in both builds: the minute rule that drops cold cache was already there before. The fixes add nothing measurable to it.

At the stop after this, the after build's footprint was 5671 MB and the Mac got 4727 MB of free pages and 1372 MB of pages out of its compressor. The before build's footprint was 9687 MB for 4940 MB of free pages and 1647 MB out of the compressor.

## 7. 12 CPU and 12 GiB, and the last agent change

The first 12 GiB run of the final build gave memory back late: 2289 MB at 2 minutes, 1959 MB at 5. A compaction during the load had left 240 MB scattered, the agent took that as the floor, and waited for 64 MB more. The agent now takes the floor only from a compaction in a quiet minute; one that runs during work leaves the floor alone. Runs after that change (`final2-12.txt`, `final2-8.txt`, `before-12.txt`):

| Idle after load | 12/12 before | 12/12 after | 4/8 after |
|---|---|---|---|
| 0 | 3643 | 2413 | 2194 |
| 30 s | | 2051 | 1871 |
| 2 min | 3627 | 2011 | 1815 |
| 5 min | 3638 | 1947 | 1759 |
| 10 min | 3637 | (6 min) 1898 | 1743 |
| guest used at the last sample | 1482 | 1523 | 1413 |
| footprint minus guest used, 2 min and last | 2138 and 2155 | 484 and 375 | 392 and 330 |

The 12 GiB VM holds about 65 MB more than the 8 GiB one for the same stack, the kernel's page array for 4 GiB more. The 160 minute run in section 6 used the agent before this last change; the change only moves the first compaction earlier.

## Answers in short

1. macOS charged `tugd` for the guest's pages, and charged a second time for every page a libkrun device had read or written. On the stack that second count was 0.95 GB at 10 minutes and grew to about 1.7 GB in 160 minutes. It was not memory: stopping the VM returned about 1.7 GB under a 2.95 GB footprint. The honest number is the footprint with each page once, which is what `tugd` reports now.
2. Really held and not needed: 0.3 GB of free memory in pieces smaller than a 512 KiB block that the agent never compacted again, 0.1 to 0.2 GB of file cache its quiet rule never dropped, and 64 MB of bounce buffer.
3. OrbStack marks free ranges at 16 KiB granularity and lets macOS take them when it is short. Its footprint drops in 4 s, but the Mac's free pages do not rise. It sat 0.55 to 0.65 GB above guest used on the same stack.
4. After the fixes Tug sits 0.33 to 0.39 GB above guest used at 8 GiB from the second minute on, and does not drift in 160 minutes.

## 8. On integration/stable, with bind mounts in the rule

The combined branch adds two agent changes and one kernel patch to what is above (`bench/results/integration/`).

**memory.reclaim and Go.** The kernel answers a write to `memory.reclaim` with EAGAIN when it freed less than asked. `os.WriteFile` took that as a full pipe and parked the goroutine until the file became writable, which never happens: a goroutine dump showed the minute loop stuck in that write for 11 minutes, and from then on the VM gave back no file cache and trimmed nothing. Its retries also dropped the cache of a repeated tar at odd moments (`00_bind_cache_before_reclaim_fix.txt`, runs 3 and 4). The agent now writes such files with a plain system call. The code was the same on `fix/trial-stability`.

**Bind mounts count as work.** The rule called a minute quiet from the data disk alone. Nothing in the guest counted bind mount traffic: the FUSE control files show only waiting requests, and since `virtio-fs-reap-without-interrupt` a waiting request raises no interrupt (a find over 44,441 files sent 25,243 requests and raised 1 interrupt; a tar of them 247,104 requests and 51,330 interrupts). The kernel patch `virtio-fs-count-requests` adds `/sys/fs/virtiofs/<n>/requests`, one increment under a lock the request already holds. A minute with 1,000 or more requests is busy; an idle VM sends none, the idle trial stack about 450 a minute. While bind mounts are busy no file cache goes, because the kernel takes the cold part from what was read last, which is what the next run reads. Once the disk and the bind mounts are both quiet, all unmapped cache goes as before. Trimming still follows the disk alone.

Tar of `bench/tmp/proj-large/node_modules` (44,441 files) on a bind mount, eight runs 36 s apart, READ requests counted by tugd with `fs-stats.patch` (`bench/scripts/tug/mem/bind_cache.sh`, load average 2.4 to 6):

| | time | READ requests | guest file cache |
|---|---|---|---|
| first run, cold | 10.39 s | 48,574 | 910 MiB |
| runs 2 to 8 | 3.19 to 3.39 s | 0 each | 910 MiB |
| first quiet minute after the last run | | | 103 MiB |
| tar after 4 quiet minutes | 9.99 s | 48,841 | 850 MiB |

The stack with `load_idle.sh`, 4 CPUs, 8 GiB, its Postgres data on a bind mount (`01_memory_load_idle.txt`, load average 5 to 7): the first quiet minute came 2.3 minutes after the load, footprint 2.02 GB against 1.47 GB used (0.55 GB above). From 7.5 minutes to the end at 25 minutes the footprint stayed between 1.75 and 1.85 GB and 0.30 to 0.40 GB above guest used. Section 7 saw 0.48 GB at 2 minutes. Whether the minutes before the first quiet one were busy from the disk or from the bind mount, where Postgres writes its checkpoint after pgbench, was not measured.
