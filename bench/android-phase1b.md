# Android phase 1b: Tug runs Android itself

Branch `feat/android-runtime`, 2026-12-15. Plan: `research/android.md`, 2.3, 2.8 and phase 1b. Dev tugd with
`TUG_HOME=~/.tug-android-rt`, 4 CPUs, 5,120 MiB, on an M4 Pro shared with two other dev VMs, so the load average
sits next to each number. Raw output in `bench/results/android-phase1b/`; scripts `spike/android/rt-boot.sh`,
`rt-mem.sh` and `rt-multi.sh`.

No Waydroid Python, LXC, D-Bus or dnsmasq. `tug android start [name]` boots a runc container on one read-only mount
of the system and vendor images (Tug's layer from `guest/android` over them), with the instance's own `/data`,
binderfs, network namespace and app session.

## Boot

| Run | Start to `sys.boot_completed` | Start to Settings' window | Load before, after |
|---|---|---|---|
| 1 | 9.88 s | 10.20 s | 2.91, 3.32 |
| 2 | 10.09 s | 10.44 s | 3.32, 3.81 |
| 3 | 10.14 s | 10.35 s | 3.81, 4.13 |

Phase 1a: 10.8 to 12.1 s from session start to `sys.boot_completed` through Waydroid's tools. `tug android start`
itself returns in 0.05 s (runc detaches); Settings is started with `am start` as soon as boot completes, since the
empty home draws no window. A new instance's first boot from an empty `/data` took 11 s for both `android2` and
`android3` (load 3.2 and 2.9).

Thaw: `tug android thaw` returns in 0.02 s, and Settings' window was back 0.61 s after it (load 5.0).

## One instance

| | Phase 1b | Phase 1a step 5 |
|---|---|---|
| Mac (`hostMemoryBytes`), idle 100 s, compacted | 1,262 MB (1,383 MB at the end of the several-instance run) | 1,301 to 1,324 MB |
| Android's Used RAM, idle | 500 MB (368 MB at the end of the run) | 458 to 505 MB |
| VM used | 1,123 MB | |
| Instance cgroup (`memory.current`) | 377 MB | |
| Mac with Settings open, right after opening | 1,794 MB, Used RAM 877 MB | |

Empty VM: not measured again; phase 1a's 502 MB. So one idle Android costs about 760 to 880 MB of the Mac, as in
phase 1a: the runtime changed how Android starts, not what it runs.

## Several instances

| Step | Mac | VM used | Per extra instance on the Mac |
|---|---|---|---|
| One idle | 1,262 to 1,383 MB | 1,123 to 1,245 MB | |
| Two idle, KSM off | 1,803 MB | 1,806 MB | 420 to 540 MB |
| Two idle, KSM on, one full scan | 1,719 MB | 1,834 MB | |
| Two, the second frozen, KSM settled | 1,613 MB | 1,663 MB | 230 to 350 MB |
| Three idle, KSM on (third booted 3 min before) | 2,240 MB | 2,233 MB | 430 to 490 MB |
| Three idle, KSM unmerged | 2,190 MB | 2,266 MB | |

- KSM reaches Android's processes: `/proc/<pid>/ksm_stat` shows merged pages in zygote (`main`), SurfaceFlinger and
  `system_server` of each instance. The kernel keeps `MMF_VM_MERGE_ANY` across `fork` and `execve` (6.18,
  `MMF_INIT_LEGACY_MASK` in `include/linux/mm_types.h`, copied in `kernel/fork.c`), so one `prctl` in the agent before
  it becomes `/init` covers every process of the instance.
- What it saved: 81 MB inside one instance (`general_profit`), 184 MB with two once it had settled
  (`pages_sharing` 52,477, about 205 MB). With three it had not settled after 3 minutes (52 MB); `ksmd` scans 100
  pages every 20 ms, so a full pass over three instances takes about a minute and merging builds over several.
- `ksmd` cost 2 to 3 percent of one core.
- ART relocates each zygote's boot image at a random address, so those pages differ between instances. Not yet
  measured: `dalvik.vm.extra-opts=-Xnorelocate`.
- Freezing stops the CPU, not the memory: the frozen instance's cgroup held 410 MB. A frozen instance is cheap on the
  Mac only because KSM had merged it into the running one.

Target of 2.8 (an extra idle instance at most 100 MB): not met. 230 MB is the best measured, frozen with KSM settled.

## Not covered or not working

- adb went offline across a freeze and thaw, and an install failed until the instance restarted. adb reconnects on
  its own after a restart.
- Clicks and keys work (Stage); the title bar band, real drags, resize by dragging and hover could not be tested
  through Stage.
- No sound: Android's audio HAL has no PulseAudio socket in `/run/xdg/pulse` (the dev config has `appSound` off).
- Golden `/data` and frozen spares (plan 2.8) are not built.
