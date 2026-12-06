# x86 Java, .NET and Go under FEX: root cause log

Started 2026-12-06. Branch `fix/x86-jit` (worktree `bench/tmp/x86fix/tree`). FEX 2612 (76adaa0f), Tug kernel 6.18.66, M4 Pro.

## Hypotheses, ranked before testing

| # | Hypothesis | Predicts | Cheapest test | Status |
|---|---|---|---|---|
| H1 | FEX delivers asynchronous guest signals at any host instruction, mid x86 instruction. The x86 context it shows is not a state the program was ever in, and what the handler writes into the context is only partly taken back. | Go (SIGURG rewrites RIP), .NET (activation signal, GC rewrites registers in the context) fail on any kernel and any FEX build, also on one CPU. Node and Python (no context rewriting) pass. | Read `SignalDelegator.cpp`. C program: thread hammered with a signal whose handler redirects RIP or edits a register. .NET with `DOTNET_ThreadSuspendInjection=0`. | confirmed: Go, and part of .NET |
| H2 | FEX misses writes to code it has already translated (HotSpot patches and reuses its code cache). | Java fails, more with C2 (more recompiles and patching); C1 only is quiet. | C program that rewrites code in place, from another thread, and through a second mapping. `-XX:-UseCodeCacheFlushing`, `-Xint`. | confirmed, two separate bugs: Java (decode race) and .NET (late writable mapping) |
| H3 | Synchronous fault context is imprecise (implicit null checks, safepoint poll). | Java fails where HotSpot resumes from a SIGSEGV at a recovery address. | C program with a faulting load in generated code and a handler that checks every register. | dead: `sigctx poll` and `sigctx null` pass on unpatched FEX |
| H4 | CPU feature mismatch in this VM (SME without SVE, AFP, FlagM, LSE2). | Fails only on this hypervisor. Same on OrbStack's kernel fits. | Dump FEX host features, `FEX_HOSTFEATURES`. | dead: the guest sees no SVE or SME, all 4 CPUs report the same part, and the causes found are in FEX's own logic |
| H5 | Tug build differences (static non-PIE, no FEXServer, patches). | Stock FEX would pass. | Earlier tester: stock PPA 2612 fails the same for Go. | dead for Go by earlier evidence |
| H6 | Guest kernel or time namespace patch breaks signal frames. | Native arm64 runtimes would fail too. | arm64 Java, .NET, Go all pass their soaks. | dead |
| H7 | Java memory growth is FEX translated code that is never freed. | FEX private mappings grow, Java heap does not. | `/proc/pid/smaps` over load cycles. | confirmed in part, see Memory |

## What the source and upstream say (read before running anything)

- `SignalDelegator.cpp` in FEX 2612: a guest signal that lands in translated code is delivered at once, at whatever host instruction it hit. `SpillSRA` copies the host registers into the x86 context and takes RIP from the host PC, so the context is a mid-instruction state. On sigreturn, `RestoreFrame_x64` takes registers back from the frame only when RIP changed (comment in the code: "XXX: Unsupported since it needs state reconstruction"); then it restarts the interrupted x86 instruction from its first byte, with registers that already hold part of its effect.
- Upstream knows: FEX issues #5810 (Go async preemption, maintainer: "known issue atm that FEX isn't async signal safe"), #5901 (after a normal sigreturn `InSyscallInfo` stays set, so the next signal frame is built from a stale RSP and overwrites live stack), #6161 (register edits without a RIP change are dropped; `State.rip` stale in the block linker). All open, none fixed in 2612 or on main (checked 2026-12-06). So this is FEX, on every kernel and CPU, which fits the earlier result that the stock PPA build fails the same on OrbStack's kernel. H4, H5, H6 are dead for this part.
- `Core.cpp` `CompileBlock`: FEX decodes the x86 bytes first (`CompileCode`) and write-protects the page afterwards (`MarkGuestExecutableRange`). A write from another thread in between is not seen, and the translation of the old or half-old bytes stays cached.
- The two Java SIGILL logs show exactly that. HotSpot makes a method "not entrant" by storing 8 bytes at its entry in one instruction: `jmp rel32` over the first 5 bytes of `mov %eax,-0x14000(%rsp)` (`89 84 24 00 c0 fe ff`). The crash PCs are entry+2 (`jloop-default-run6`) and entry+3 (`crashA`). Old first byte `89` with the new second byte (`fb`, `db`) is a 2 byte `mov`, and what follows it in the new bytes is `67 44 07` (invalid) in one log and `5e` (pop) then `4e 07` (invalid) in the other. FEX's decoder read byte 0 before the store and the rest after it.
- `TrackMmap`: a writable shared mapping made after code from the same memory was translated is not write-protected, so writes through it are never seen. .NET's W^X writes all code that way.

## Reproducers (bench/scripts/tug/x86/sigctx.c, smc.c; static x86-64, built in `tugbuild-x86cc`)

Command: `docker run --rm --name x86fix-repro -v bench/tmp/x86fix/bin:/x:ro alpine /x/<test> <mode> 3`, with `--label tug.x86=qemu` for QEMU.

| Test | What it copies | FEX 2612 shipped | QEMU |
|---|---|---|---|
| sigctx redirect | #5810: SIGURG handler sets RIP to a stub that jumps back | FAIL 4333 of 4380 rounds wrong | pass |
| sigctx inject | Go async preemption: handler pushes RIP, runs a stub that saves and restores every register | SIGSEGV | pass |
| sigctx edit | .NET GC moving an object: handler changes a register, RIP untouched | FAIL every round (edits dropped) | pass |
| sigctx frame | #5901: handler returns, deep frames must survive | stack smashing detected | pass |
| sigctx poll | HotSpot safepoint poll: page flipped by another thread, handler checks RIP and registers, resumes elsewhere | pass | pass |
| sigctx null | implicit null check, resume at a recovery address | pass | pass |
| smc patch | HotSpot not-entrant patch: 8 byte store over a function entry while 3 threads call it | FAIL "ran code that was never written" | pass |
| smc fresh / flip | new code over old in place, with and without mprotect | pass | pass |
| smc mirror | written through a second mapping that exists all along | pass | FAIL |
| smc remap | written through a second mapping made for each write (.NET W^X) | FAIL every round | FAIL |

So H3 (synchronous fault context) is dead, H1 and H2 are confirmed, and H2 has two separate parts (decode race, late writable mapping).

## .NET experiments

`bench/scripts/tug/x86/quick.sh x86fix-dotnet-amd64 18311 --platform linux/amd64 <args>` (crud.py three times, /stress once):

| Args | Result |
|---|---|
| none (FEX) | crud 2/3, exit 139 after 9 s, AccessViolationException |
| `-e DOTNET_ThreadSuspendInjection=0` (FEX) | crud 1/3, exit 139 after 5 s |
| `-e DOTNET_INTERNAL_ThreadSuspendInjection=0` (FEX) | crud 0/3, exit 139 after 1 s |
| `--label tug.x86=qemu -e DOTNET_EnableWriteXorExecute=0` | crud 3/3, /stress 200, 20 s, still running |

So signals alone do not explain .NET under FEX: the code write tracking does (W^X on: late mapping; W^X off: decode race). And .NET under QEMU is QEMU's known blind spot for a second mapping, with a one variable workaround.

With dev builds of FEX run as the container's entrypoint (`--entrypoint /x/fex-NAME`, same quick test):

| FEX build | Result |
|---|---|
| 2612 + Tug patches (`fex-base`) | 0 of 4 runs survive |
| + patches 0004 and 0005 (`fex-smc`) | 2 of 3 survive |
| + patch 0006 (`fex-all`) | 6 of 6 survive |

## Root causes

All four are defects in FEX 2612 itself. None depends on Tug's kernel, the hypervisor, the CPU or how Tug builds FEX.

1. Code is decoded before its page is write-protected (Java, and .NET with W^X off). `CompileBlock` translates a block and write-protects its guest pages afterwards. A write from another thread in between is not noticed, and the translation of old or half-old bytes stays cached. HotSpot's not-entrant patch is such a write. What singles it out: the two SIGILL logs decode exactly as "old first byte, new remaining bytes"; `smc patch` fails on unpatched FEX and passes under QEMU; `FEX_SMCCHECKS=full` cannot help because it validates against the same torn decode; C1-only Java is quiet because it rarely makes methods not entrant.
2. A writable mapping made after translation is not write-protected (.NET). `smc remap` is wrong in every round on unpatched FEX. .NET with suspension signals turned off still crashed, and with only fixes 1 and 2 it survived 2 of 3 quick runs against 0 of 4. One CPU does not help because it is not a race.
3. Asynchronous signals are delivered in the middle of an instruction and context edits are dropped (Go, .NET garbage collection, the rest of the .NET crashes). FEX issues #5810, #5901 and #6161. `sigctx redirect`, `inject`, `edit` and `frame` fail on unpatched FEX and pass under QEMU. A build of 2612 without Tug's Go workaround and without the fixes (`fex-nogo`) crashes `mt.go` within seconds: `fatal error: fault`, `unexpected fault address 0xd64a` (`out/go-baseline.txt`).
4. Replaced code buffers are never freed while a thread that does not compile still points at them (Java memory). After 3 minutes of load `/proc/1/maps` of the JVM showed FEX code buffers of 16, 64 and 5 times 127 MiB.

.NET under QEMU is a separate, known limit of QEMU user mode: it does not see writes through a second mapping (`smc mirror` and `smc remap` fail under QEMU). `DOTNET_EnableWriteXorExecute=0` makes .NET write in place.

## Fixes (guest/fex/patches, applied by guest/fex/build.sh)

| Patch | What it does |
|---|---|
| `0004-protect-code-pages-before-decoding` | The decoder write-protects each page before it reads the first byte from it. |
| `0005-protect-late-writable-mappings-of-code` | A shared mapping that becomes writable while the same memory is mapped executable starts read-only on the host. The first write faults and drops the stale code. |
| `0006-deliver-async-signals-at-guest-block-starts` | Asynchronous signals outside a system call are queued and delivered at the next interrupt check. Checks sit at every entry point of translated code, at the guest block that starts each loop, and in the dispatcher before a system call handler runs. Sigreturn from such a delivery restores every register from the frame. Also restores the system call marker on every sigreturn, resets the host stack pointer when returning through the dispatcher, and stores the guest RIP in the block linker. |
| `0007-release-replaced-code-buffers` | A thread moves to the newest code buffer when it returns from a system call. |
| removed: `0003-turn-off-go-async-preemption` | Not needed any more. `0004-hand-over-to-qemu` is now `0003`. |

The first version of 0006 put a check at the start of every guest block. That cost 12% on the node CPU benchmark (2.68 s against 2.39 s) and 15% on a shell loop. Checks only at entry points and loop heads cost 3.5% and 4.5% (2.47 s, 1.41 s; three runs each, `--entrypoint /x/fex-base|fex-ship|fex-loop`). All reproducers pass with either.

## Memory

`bench/tmp/x86fix/memwatch.sh fex-ship 110` (Java server, 3 GiB limit, /stress and 2000 POSTs per cycle, `/proc/1/smaps` split by `breakdown.py`), MiB:

| Cycle | Container | FEX code buffers | FEX lookup tables | FEX other | Guest (JVM) |
|---|---|---|---|---|---|
| 10 | 1219 | 148 (3 buffers) | 123 | 167 | 776 |
| 30 | 1437 | 418 (5) | 167 | 187 | 585 |
| 50 | 1434 | 358 (5) | 192 | 240 | 526 |
| 70 | 1446 | 262 (4) | 240 | 230 | 617 |
| 90 | 1278 | 176 (3) | 270 | 231 | 591 |
| 110 | 1594 | 335 (4) | 244 | 280 | 657 |

- Before patch 0007 the code buffers alone reached 466 MiB after 3 minutes and kept growing: the soak was killed for memory at cycle 32 (`out/soak-java-fex-no-memory-fix.txt`). With it 3 to 5 buffers stay alive and the 10 minute soak at 1792 MiB ends without a kill.
- Not fixed: FEX's per-thread lookup tables and its other heap still grow, about 15 MiB a minute together at the end of this run. A JVM under FEX uses about 1 GiB more than on arm64 (arm64 soak: 315 to 598 MiB). The lookup tables are bounded (16 MiB a thread at most); the other heap was not followed up.
- Node rises the same way as before the fixes (575 to 1053 MiB in 4 minutes now, 545 to 1335 before).
- Python with /stress alone is flat: 700 MiB under FEX (each worker 230 MiB of guest memory and 75 MiB of FEX), 510 MiB on arm64 (`out/final/pymem-*.txt`). In the soak, with CRUD and POST load too, the container grows about 150 MiB a cycle, the same slope as before the fixes (502, 671, 820, 916 MiB then; 497, 698, 824 now). Not followed up.

## The Python hang is the test server's own race

The Python server's /stress hung in 4 of 40 calls in these runs, as it did once in the earlier trial (finding F7). Each time one worker of the fork `Pool(8)` sat in `sem_wait` on the pool's queue lock with the parent in `wait4` for it.

- CPython's `Pool.terminate` takes the queue lock and keeps it, then sends SIGTERM to workers that are still alive. A worker that reaches the lock after the parent never gets its exit message and has to die from the SIGTERM.
- The pool is forked from a uvicorn worker, which handles SIGTERM in Python without exiting. The fork child inherits that handler, so SIGTERM does not kill it.
- `bench/tmp/x86fix/py/forkterm.py`: a fork child with such a handler, blocked on a lock, survives SIGTERM on native arm64 and under FEX alike.
- `bench/tmp/x86fix/py/poolhang.py`: holding one worker back with SIGSTOP for a second while the pool shuts down hangs the shutdown on native arm64 too. Without the handler it does not hang.

So emulation only makes the worker late more often. It is not a FEX fault and no patch here changes it.

## Proof on the final build (patches 0001 to 0007, installed in the VM)

Soaks: `bench/scripts/tug/x86/soak.sh NAME IMAGE PORT MINUTES --platform linux/amd64`, 1792 MiB limit, results in `bench/tmp/x86fix/out/final/`. The `core_dev_setup` containers and a second Tug VM were running on the Mac during all runs, before and after.

| Server | Build | Cycles | Crashes | Hangs | Killed for memory | Memory MiB first, max, last | POST per second | CPU step ms (arm64) |
|---|---|---|---|---|---|---|---|---|
| Java 21, 10 min | before | 115 | 0 in this run; 4 fatal errors in about 20 starts, 1 in 8 fresh starts | 0 | 2 | 967, 1776, 1464 | 6221 | 1539 (329) |
| Java 21, 10 min | after | 114 | 0 | 0 | 0 | 971, 1655, 1538 | 5916 | 1576 |
| .NET 8, 10 min | before | 102 | 59 | 0 | 0 | 514, 557, 517 | 1976 | 511 (327) |
| .NET 8, 10 min | after | 137 | 0 | 0 | 0 | 506, 1046, 937 | 4131 | 513 |
| Go, 4 min, preemption on | before | crashes at once without the workaround patch | | | | | | |
| Go, 4 min, preemption on | after | 67 | 0 | 0 | 0 | 154, 370, 361 | 6132 | 279 (202) |
| Python 3.12, 4 min | before | 4 | 0 | 1 | 0 | 502, 916, 916 | 2291 | 2261 (902) |
| Python 3.12, 4 min | after | 2 and 2 in two runs; 21 in a run on the build with a check in every block | 0 | 1 in each run, see above | 1 in the 21 cycle run | 497, 824, 824 | 2183 | 2358 |
| Node, 4 min | before | 67 | 0 | 0 | 0 | 545, 1335, 1335 | 5368 | 400 (230) |
| Node, 4 min | after | 65 | 0 | 0 | 0 | 575, 1053, 1053 | 5255 | 420 |

- The .NET memory rises for the first 5 minutes and then stays between 880 and 950 MiB.
- The one CRUD failure in the Node run and the one in the first Java run are the Mac running out of client ports (`OSError(49, "Can't assign requested address")`, 17071 sockets in TIME_WAIT), not the servers.
- Go: `threads.sh 300` ran `mt.go` for 1087 rounds in 5 minutes with no fault (1039 with preemption off before), 40 of 40 sha256 sums right, and the negative check still fails as it should. `go build -a cmd/vet` with the amd64 Go 1.25 toolchain: 3 of 3 runs pass in 28 to 29 s (3 of 3 died within 0.1 s before the workaround). The Go server's `GODEBUG` is empty.
- Java fresh starts, each loaded while its code is still being compiled (`starts.sh x86fix-java-amd64 24 --platform linux/amd64`): 0 crashes in 24, against 1 in 8 before (`jloop-default.txt`). This is the test that shows the Java crash, the 10 minute soak had none before either.
- `regress.sh 3`: 12 of 12 reproducers pass (`out/final/regress.txt`).
- .NET under QEMU with `-e DOTNET_EnableWriteXorExecute=0`: 27 cycles in 4 minutes, 0 crashes, memory 346 to 591 MiB, compiled loop 3552 ms against 513 under FEX. Without the variable it returned 500 on cycle 1 and hung on cycle 2.

Speed (`bench.sh`, 3 runs each, seconds):

| Test | arm64 | FEX before | FEX after |
|---|---|---|---|
| sha256 of 300 MB | 0.88 to 0.90 | 1.56 to 1.58 | 1.47 to 1.49 |
| shell loop, 1M | 0.91 to 0.97 | 1.35 to 1.37 | 1.39 to 1.40 |
| node CPU benchmark | 1.23 to 1.29 | 2.41 to 2.43 | 2.49 to 2.53 |
| npm ci, large project | 7.4 to 9.1 | 11.8 to 13.3 | 12.4 to 13.4 |
| redis-commander first reply | | 0.78 to 0.94 | 0.86 to 0.96 |

## What remains

| Problem | State | Way round it |
|---|---|---|
| JVM under FEX: FEX's own memory rises slowly under load | open | a limit of 2 GiB or more, the arm64 image, or `tug.x86=qemu` (flat near 770 MiB, compiled code 3 times slower) |
| Python and Node containers under FEX grow under mixed load | open, as before the fixes | the arm64 image |
| .NET under QEMU | QEMU limit | `DOTNET_EnableWriteXorExecute=0`, or stay on FEX |
| A loop inside one x86 instruction (`rep movs` over a huge range) holds a signal until it ends | accepted | none needed so far |

The default translator stays FEX.
## Draft upstream reports for FEX (not filed)

These drafts report the bugs and the reproducers only. Read FEX's CONTRIBUTING.md before offering any of the patches in `guest/fex/patches`.

### Report 1: mtrack decodes guest code before write-protecting it, so a concurrent write leaves a stale or torn translation cached

FEX-2612 (76adaa0f), arm64 Linux 6.18, 4K pages, default `SMCChecks=mtrack`.

`ContextImpl::CompileBlock` runs `CompileCode` (decode and translate) and only afterwards calls `SyscallHandler->MarkGuestExecutableRange` for pages that had no code before. A guest thread that writes to the page between the decoder's reads and the `mprotect` takes no fault, so nothing is invalidated. The block that was translated from the old bytes, or from a mix of old and new bytes because the decoder reads byte by byte, stays in the lookup cache until something else invalidates the page.

HotSpot hits this. `NativeJump::patch_verified_entry` makes an nmethod not entrant with one 8 byte store over its verified entry while other threads call it. Two `hs_err` files from JDK 21.0.13 show SIGILL at entry+2 and entry+3: the original first byte `89` (`mov %eax,-0x14000(%rsp)`) decoded together with the new second byte of the `jmp rel32` gives a 2 byte `mov`, and the bytes after it are not an instruction. About 1 in 5 JVM starts under load died this way or with a jump to a garbage address.

Reproducer (`smc.c patch`, attached): one thread swaps the first 8 bytes of a function in an RWX page between `mov $1,%eax; ret` and `jmp +3` (to `mov $2,%eax; ret`) with one atomic store, three threads call it and check the result against a generation counter. Native and QEMU: 0 stale, 0 torn. FEX-2612: executes bytes that were never written (SIGTRAP, SIGILL or a wrong value) within a second.

Suggested direction: write-protect a page before the decoder reads its first byte from it (the decoder already tracks the pages it enters), keeping the call after compilation for the lookup cache bookkeeping. With that change the reproducer passes 300,000 writes.

### Report 2: mtrack does not protect a writable shared mapping created after code from the same memory was translated

`MarkGuestExecutableRange` write-protects the writable mirrors of a shared code page that exist when the page is first translated. `TrackMmap` and `TrackMprotect` do not protect a mirror that becomes writable later, so writes through it are never seen and the old translation keeps running.

.NET's W^X (on by default since .NET 7) maps its executable heaps from a memfd and creates a temporary writable view for every write. Under FEX every method compiled or patched after first execution of its page could keep its old translation. .NET 8 ASP.NET under load: `AccessViolationException` in `ThreadPoolWorkQueue.Dispatch`, bogus `ArgumentOutOfRangeException` and `NullReferenceException`, exit 139 within seconds. With `DOTNET_EnableWriteXorExecute=0` the same program hits Report 1 instead.

Reproducer (`smc.c remap`, attached): memfd mapped once `PROT_READ|PROT_EXEC`; each round maps it again `PROT_READ|PROT_WRITE`, writes `mov $imm,%eax; ret`, unmaps, calls. FEX-2612: wrong in every round after the first 16. (`smc.c mirror`, where the writable mapping exists from the start, passes.)

Suggested direction: when `mmap` or `mprotect` makes a shared mapping writable and the same resource has an overlapping executable mapping, start it `PROT_READ` on the host. The existing SIGSEGV path then invalidates all mirrors of the page on the first write.

### Report 3: replaced shared code buffers stay alive while any thread that does not compile still points at them

A thread moves to the newest `CodeBuffer` only in `AllocateCodeBufferInSharedCache`, that is when it compiles. Threads that keep running already translated code, or wake up rarely, keep a reference to an old buffer, so it is never freed. A JVM under load fills a 128 MiB buffer about every 40 s (HotSpot keeps writing to pages that hold running code, so pages are invalidated and retranslated). After 3 minutes `/proc/pid/maps` showed 16, 64 and five 127 MiB `rwxp` buffers; RSS grew 30 to 55 MiB per load cycle until the cgroup limit.

Suggested direction: also move a thread to the latest buffer when it returns from a system call, where it is in the dispatcher and holds no translated code (signal frames are already covered by `SignalHandlerCodeBuffers`). With that the same JVM stays between 1.0 and 1.5 GiB.

### Data for existing issues #5810, #5901, #6161

The approach discussed in #5810 (defer asynchronous signals that land outside a system call to the existing `DeferredSignalFrames` and `InterruptFaultPage` path, with a check at every entry point of translated code and at the block that starts each guest loop) holds on Apple M4 under Hypervisor.framework too. Details that mattered here:
- A check in every block cost 12% on a node CPU benchmark; entry points and loop heads only cost 3.5%.
- A check in the dispatcher's system call entry, after `InSyscallInfo` is set, so a queued signal reaches its handler before a system call that may block. Without it a wake-up signal can sit in the queue for the length of a sleep.
- At the end of a deferring section inside a helper called from translated code (not in a system call, not in the dispatcher) the thread state is stale: step over the store and take the signal at the next check.
- Sigreturn to the dispatcher must reset the host stack pointer, or each redirect leaks the interrupted block's spill slots. Keeping the dispatcher-level stack pointer per signal nesting level covers synchronous faults too.
- `InSyscallInfo` has to be saved and cleared at every delivery and restored at every sigreturn, also for signals taken inside a system call.
