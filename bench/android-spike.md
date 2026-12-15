# Android on Tug, phase 0 spike

Branch `feat/android`, 2026-12-15. Plan: `research/android.md`, section 4. Every run used a hand-started tugd from this worktree with `TUG_HOME=~/.tug-android` (4 CPUs, 6144 MiB, subnet 192.168.233.0, `appSound` false), docker context `tug-android`, next to the installed Tug, which was never touched. M4 Pro, macOS 27, on mains power. The Mac's 1-minute load average was 3.1 to 7.0 throughout and is given next to each number. Raw output is in `bench/results/android-spike/`, scripts in `spike/android/`.

Image: Waydroid's LineageOS 20 (Android 13), `lineage-20.0-20260927-VANILLA-waydroid_arm64_only-system.zip` and `lineage-20.0-20261022-MAINLINE-waydroid_arm64_only-vendor.zip`. Size and SHA-256 matched the OTA feed (`fetch.log`). The plan named the `arm64` images; the lead switched to `arm64_only` during the run, because Apple silicon has no AArch32 and the 32-bit zygote is dead weight. Waydroid 1.6.3 agrees: it logs "AArch64 CPU does not appear to support AArch32, assuming arm64_only".

## Gate

| Item | Result | Evidence |
|---|---|---|
| Android boots on Tug's kernel | pass | `sys.boot_completed` = 1 in 5 boots; `kernel-check.txt`, `run2.txt` to `run5-slim.txt` |
| An Android window shows through Tug's window host | pass | `full-ui.png`, `settings-own-window.png`, after one compositor fix (below) |
| It takes clicks and keys | pass | Settings search opened by a click, `wifi` typed with key presses, results listed: `settings-search-wifi.png` |
| `adb install` from the Mac | pass | `adb.txt`: connect, streamed install of F-Droid 2.0.3 in 0.56 s, `am start` cold in 186 ms, `logcat -d` |
| `FAKE_PACKAGE_SIGNATURE` | absent | `fake-signature.txt`: no match among 805 permissions, and no permission containing "spoof" |

## Numbers, Tug Android against the emulator

Emulator: AVD `pb_kiosk` (Android 17, API 37.1, Play Store, 16K pages), headless, `-no-snapshot-load -no-snapshot-save -read-only -port 5600`. The user's emulator was not running. The AVD has no `snapshots` folder, so there is no quick-boot snapshot to measure. The emulator raised RAM from 3072 to 4096 MB on its own ("Increasing RAM size to 4096MB").

| | Tug, Waydroid LineageOS 20 | Emulator pb_kiosk | Load |
|---|---|---|---|
| First boot of a new `/data` | 36 s, manager start to "Android with user 0 is ready" (`run1-session.log`). `run1.txt` says 207 s: that run polled through `waydroid shell`, which waited while Waydroid had frozen Android with no window | | not recorded |
| Boot to `sys.boot_completed` | 12.0 to 14.9 s from Waydroid's session start; 20.1 to 23.2 s from `docker run` (4 runs) | 11.5 s cold | 3.4 to 4.9; 3.7 |
| To the first Android window in the compositor | 20.2 s from `docker run`, 0.1 s after boot completed (`run2.txt`) | no window | 3.8 to 4.1 |
| Mac memory, VM before Android | 482 MB fresh (`mem-before-fresh`), 619 MB after an earlier Android run (`mem-before`) | | 4.9; 3.4 |
| Mac memory, idle after boot | 1,658 and 1,664 MB (`mem-idle`, `mem-idle2`) | 3,840 MB footprint; `phys_footprint` 7,930 MB | 3.1 to 3.4; 3.7 |
| Mac memory, Settings open | 1,766 and 1,799 MB (`mem-app2-settings`, `mem-app-settings`) | not measured | 3.4, 6.8 |
| Android's own "Used RAM" at idle | 1,004 MB (732 PSS + 272 kernel) of 6 GB | 2,541 MB (2,086 PSS + 455 kernel) of 4 GB | |

Mac memory for Tug is `hostMemoryBytes` from `tug status --json` for the dev home, measured 100 s after boot (60 s after opening an app); `footprint` of tugd agreed within 80 MB each time (`mac.txt` in each folder). It is the whole VM: Docker, the compositor and Android. For the emulator it is `footprint` of `qemu-system-aarch64-headless` 60 s after boot. The two `footprint` lines differ for qemu and agree for tugd; I did not find out why.

The window time does not include opening the Mac window: the spike opens the host by hand through Stage, so time from the compositor's window to the Mac window was not measured. The window was already on the desk when Stage's `open` returned.

Host CPU, Settings in its own window, `cpu.py`, two rounds each, % of one core over 10 s (`cpu.jsonl`). The scroll is Android's own `input swipe` from adb, back and forth, so it starts a Java process twice a second, and that cost is inside tugd's number.

| | fps at the host | window host | tugd (the VM) | compositor | surfaceflinger | composer | Load |
|---|---|---|---|---|---|---|---|
| Idle | 0.0, 2.7 | 0.0%, 0.2% | 5.2%, 9.0% | 0.0%, 1.3% | 0.0%, 0.2% | 0.2%, 0.4% | 4.0 to 4.7 |
| Scrolling | 51.0, 50.6 | 4.1%, 4.0% | 144.9%, 146.7% | 25.4%, 25.5% | 2.4%, 2.5% | 6.6%, 6.6% | 4.1 to 4.4 |

Android ran at 3024x1898 pixels (the window's 1512x949 points at 2x) with SwiftShader. 51 fps against a 60 Hz Android display is below the plan's 60 fps bar.

## Where Android's memory goes

Idle after boot, no window open, kernel with `CONFIG_ANON_VMA_NAME` (`mem-idle2/dumpsys-meminfo.txt`). VM `/proc/meminfo` at the same moment: AnonPages 735 MB, Cached 501 MB of which Shmem 137 MB, Slab 80 MB, PageTables 42 MB, KernelStack 19 MB; before Android: AnonPages 52 MB, Cached 175 MB.

By process, biggest first:

| PSS | Process | Note |
|---|---|---|
| 159 MB | `com.android.launcher3` | 91 MB of it native heap: drawing at 3024x1898 on the CPU |
| 154 MB | `surfaceflinger` | composites every layer in SwiftShader |
| 127 MB | `system` (system_server) | persistent |
| 109 MB | `com.android.systemui` | persistent; status bar and navigation bar nobody sees in a Mac window |
| 93 MB | `com.android.settings` | already running with no window open; after slimming it is `FallbackHome` |
| 26 MB | composer HAL (`composer@2.1-service`) | Waydroid's Wayland client |
| 26 MB | `com.android.providers.media.module` | |
| 15 MB | `org.fdroid.fdroid` | cached from an earlier run |
| 14, 11, 10, 9, 9 MB | permission controller, network stack, deskclock, phone, inputmethod | phone and network stack are persistent |
| 5 to 8 MB each | about 25 more: acore, statementservice, keychain, media, seedvault, calendar provider, lineageparts, printspooler, managedprovisioning, dynsystem, waydroidupdater, ... | |

By kind: Native 371 MB, Other mmap 151 MB, `.so` 85 MB, Dalvik 80 MB, `.dex` 64 MB, `.art` 42 MB, Dalvik Other 38 MB, `.apk` 35 MB, Unknown 35 MB, `.jar` 31 MB, Stack 20 MB, `.oat` 12 MB. Native processes together 268 MB (surfaceflinger 154, composer 26, then camera, webview zygote, zygote64, media and audio servers at 4 MB each). SurfaceFlinger reports 61 MB of graphic buffers.

Persistent processes (`persistent.txt`): system, systemui, networkstack, se (secure element), phone.

Before `CONFIG_ANON_VMA_NAME`, 528 MB of the same idle state was "Unknown" and Native and Dalvik read 0 (`mem-idle`).

Opening Settings in its own window added 100 to 140 MB on the Mac; Settings went to 135 MB PSS and the composer to 43 MB.

## Slimming pass

`slim.sh` ran `pm disable-user --user 0` on 27 installed packages and set `max_cached_processes` to 4, then Android was started again (`slim.txt`, `run5-slim.txt`, `mem-idle3-slim`, `mem-app3-slim-settings`).

- Android tolerated every disable: boot completed in 14.9 s as before. `com.android.nfc` threw `SecurityException: Shell cannot change component state` but is listed as disabled afterwards.
- After the restart only 9 stayed disabled: eleven, launcher3, etar, jelly, contacts, printspooler, aperture, nfc, gallery3d. phone, telecom, smspush, deskclock, seedvault, calyx contacts backup, dynsystem, waydroidupdater, calendar provider, managedprovisioning, onetimeinitializer, statementservice and egg were enabled again at boot. I did not find what re-enables them. `max_cached_processes` stayed at 4.
- Memory did not fall: 1,791 MB on the Mac at idle (load 7.0), 1,917 MB with Settings, Android "Used RAM" 1,079 MB. Without launcher3, `com.android.settings/.FallbackHome` became home and Settings holds 142 MB at idle, about what the launcher held.

The lesson for phase 1: disabling apps buys little. Most of the memory belongs to the processes that draw. Each one keeps buffers for a 3024x1898 display in its native heap, and SwiftShader composites them, plus systemui. The levers are a display only as large as the app's window, no systemui, a home activity that draws nothing, and no persistent phone or secure element.

## What I changed in Tug, and why

- `tugd`: with `TUG_NO_WINDOW_HOSTS=1`, a tugd with its own `TUG_HOME` logs `window host for <name> left to the tester: --session <id>` instead of running `open -n -a`, so test windows open only on Stage's desk (`3a3a055`). The installed home ignores the variable.
- Compositor: a window whose root buffer is drawn below 1x now gets the session's scale. Waydroid's composer gives its root surface a 1x1 buffer stretched to the window by a viewport and puts Android's layers in subsurfaces (`wayland-hwc.cpp`, lines 631 to 632). The canvas came out 1x1 at scale 0, and the window host died on `CALayer position contains NaN` (`25aef75`).
- Kernel (`0f659b5`): binder, binderfs, sw_sync and the system dma-buf heap were already in the fragment; the build confirmed them in `config-arm64` and nothing else was missing for boot, windows or adb. Added `CONFIG_ANON_VMA_NAME`, so that Android's meminfo names its heaps. Android boots without it.
- The window host copy for Stage is `build/android/host/Tug Android Host.app`: `LSEnvironment` `TUG_HOME`, its own bundle id, signed ad hoc.

## What broke and how I got past it

- `waydroid init -i <dir>` in 1.6.3 still downloads its own images. The images are bound to `/etc/waydroid-extra/images`, a preinstalled path, and `waydroid init -f` runs without `-i`.
- D-Bus activation starts Waydroid's container manager with no `/usr/sbin` on its `PATH`. It then dies on `modprobe` (`FileNotFoundError`) while probing ashmem. `inside.sh` starts the manager itself with a full `PATH`.
- LXC refused to start when the PulseAudio socket Waydroid binds was missing. Sound is off, so `as-dev.sh` puts a bound but unused Unix socket there.
- `docker exec` does not get the environment Tug gave the container's first process, so the scripts read `WAYLAND_DISPLAY` from `/proc/1/environ`.
- Waydroid binds the Wayland socket only when the session's user owns it. Tug's socket is root's (mode 777), so `inside.sh` chowns it to uid 1000 (Ubuntu's `ubuntu` user). Phase 1 runs no Waydroid tools and has no such check.
- LXC logs `Could not enable "+cpuset +cpu +io +memory +hugetlb +pids" controllers` even though `inside.sh` moves the container's processes into a child cgroup first. Android starts anyway.
- Waydroid freezes Android when no window shows. `persist.waydroid.suspend=false` keeps it running for the measurements.
- The first click after the window opened arrived at 0,0. Waydroid ignores motion until a `wl_pointer.enter`, and Stage's click came without a motion before it. After one hover, clicks landed where aimed (1400,672 px for 700,336 points).
- Stage's `type` put `aaaa` for `wifi`, and its `press` put the right letters. Waydroid has no text-input protocol, so the host sends key codes, and Stage's typed characters carry the key code of A. A real keyboard sends real key codes; I did not test one.

## Findings that change phase 1

- Windows: with `multi_windows` on, each Android task is its own Mac window, but every window is the whole Android display (1512x949 points). The task sits in the middle as a freeform window with Android's own caption bar (back, minimise, maximise, close). The rest of the window shows white where Waydroid draws nothing, and stale layers of earlier tasks showed in the full UI (`settings-search-typed.png` against Android's own `android-screencap-full-ui.png`). The input method came up as a third Mac window titled "InputMethod". A new Mac window opened each time the title changed (window ids 37687, 37699, 37707). Phase 1 needs tasks sized to their Mac window and no Android caption: freeform bounds set from the window, or one task per display.
- Memory: see the section above. The plan's gate of "under 1.5 GB more Mac memory than Tug alone" is met at idle (+1.18 GB over a fresh VM), but it is far from "the app plus the smallest Android". The display size and systemui are the first things to cut, not packages.
- Boot: the emulator cold-booted Android 17 in 11.5 s on this Mac, slightly faster than Tug's 12 to 15 s from session start and well under Tug's 20 to 23 s from `docker run`. About 8 s of Tug's time is the spike's own setup (`docker run`, D-Bus, `waydroid upgrade --offline`, the manager), which phase 1's runc launch does not do. The plan's "launcher window in under 10 s" is not met by this setup.
- Memory against the emulator: about 1.7 GB against 3.8 GB on the Mac, and 1.0 GB against 2.5 GB used inside Android.
- microG: no signature spoofing in the image, as the plan expected. Phase 3 needs the `services.jar` patch.
- adb works over TCP with `ro.adb.secure=0` and no prompt. `ro.debuggable=1` took effect through `[properties]` and `waydroid upgrade --offline`.

## Not tested, or not through Stage

- Anything in a window's title-bar band, real pointer drags, window resize by drag, and hover feedback. Stage cannot test them.
- Time from the compositor's window to the Mac window. The host was opened by hand.
- Typing with a real keyboard (above), clipboard, sound (off), and Retina scrolling with a trackpad. The scroll test used adb swipes inside Android.
- The emulator's quick boot (no snapshot exists) and its memory with an app open.
- The compositor's own tests were not run after the change. The change was checked only by the windows above.
