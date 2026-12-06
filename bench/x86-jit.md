# x86 Java, .NET and Go under FEX: root cause log

Started 2026-12-06. Branch `fix/x86-jit` (worktree `bench/tmp/x86fix/tree`). FEX 2612 (76adaa0f), Tug kernel 6.18.66, M4 Pro.

## Hypotheses, ranked before testing

| # | Hypothesis | Predicts | Cheapest test | Status |
|---|---|---|---|---|
| H1 | FEX delivers asynchronous guest signals at any host instruction, mid x86 instruction. The x86 context it shows is not a state the program was ever in, and what the handler writes into the context is only partly taken back. | Go (SIGURG rewrites RIP), .NET (activation signal, GC rewrites registers in the context) fail on any kernel and any FEX build, also on one CPU. Node and Python (no context rewriting) pass. | Read `SignalDelegator.cpp`. C program: thread hammered with a signal whose handler redirects RIP or edits a register. .NET with `DOTNET_ThreadSuspendInjection=0`. | see below |
| H2 | FEX misses writes to code it has already translated (HotSpot patches and reuses its code cache). | Java fails, more with C2 (more recompiles and patching); C1 only is quiet. | C program that rewrites code in place, from another thread, and through a second mapping. `-XX:-UseCodeCacheFlushing`, `-Xint`. | open |
| H3 | Synchronous fault context is imprecise (implicit null checks, safepoint poll). | Java fails where HotSpot resumes from a SIGSEGV at a recovery address. | C program with a faulting load in generated code and a handler that checks every register. | open |
| H4 | CPU feature mismatch in this VM (SME without SVE, AFP, FlagM, LSE2). | Fails only on this hypervisor. Same on OrbStack's kernel fits. | Dump FEX host features, `FEX_HOSTFEATURES`. | open, low: Node and Python are clean |
| H5 | Tug build differences (static non-PIE, no FEXServer, patches). | Stock FEX would pass. | Earlier tester: stock PPA 2612 fails the same for Go. | dead for Go by earlier evidence |
| H6 | Guest kernel or time namespace patch breaks signal frames. | Native arm64 runtimes would fail too. | arm64 Java, .NET, Go all pass their soaks. | dead |
| H7 | Java memory growth is FEX translated code that is never freed. | FEX private mappings grow, Java heap does not. | `/proc/pid/smaps` over load cycles. | open |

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
