# Android apps on Tug: plan

Written 2026-12-15 on branch `feat/android` (from `integration/stable` 9c60d4e). Facts below were read from source code or upstream pages on that day; anything not run on this Mac is marked **unverified**.

## 1. What the user gets

- `tug android start` boots a stripped Android with no Google apps inside Tug's VM in seconds.
- Each Android app opens as its own Mac window, and later as its own Mac app in `~/Applications/Tug Apps`, the same way Linux apps do today.
- `adb` sees it on the Mac's localhost, so Android Studio's Run, Debug, Logcat and Layout Inspector work as with any device.
- microG stands in for Google Play services: apps that check for Play services find it, push tokens come through, and nothing from Google is installed.
- It is a development device. Play Integrity, Google Sign-In and paid Play features are out of scope.

The first goal is memory (the user, 2026-12-15): an app that needs 300 MB must not cost 1.5 GB of the Mac. You pay for your app plus the smallest Android that can run it, and nothing for a phone around it. Section 2.7 says how.

The baseline it must beat is the user's AVD `pb_kiosk`: Android 17 (API 37.1) with the Play Store, 16K pages, 3 GB of RAM, booted as a full VM by the emulator. Phase 0 measures its cold boot and memory on this Mac instead of guessing.

## 2. Decisions

### 2.1 Android runs as a container in Tug's VM, not as its own VM

Android's user space shares the kernel of Tug's VM, started by Tug's agent with runc, as machines are. This is how Waydroid runs Android on Linux.

Why:
- Boot is Android's user space only. The kernel, network, disk and the VM are already up for Docker.
- Everything Tug already built applies unchanged: the compositor and window host for windows, port forwarding for adb, PulseAudio for sound, free page reporting for memory, launchers for apps.
- The cost is one kernel feature, binder, built into Tug's kernel (`CONFIG_ANDROID_BINDER_IPC`, `CONFIG_ANDROID_BINDERFS`). Tug's kernel has no modules (`# CONFIG_MODULES is not set`), so it must be built in. Its pages are already 4K (`config-arm64`), which Android 13 needs.

Rejected:
- **An Android VM from AOSP or emulator images on libkrun.** Cuttlefish images expect crosvm's devices and host services (keymint in `secure_env`, the modem simulator); emulator images expect QEMU's goldfish devices. Either needs a full kernel boot and its own graphics path, and Android draws one screen, so a Mac window per app would need a virtual display per app and video encoding between them (what `scrcpy --new-display` does). libkrun PR 844 reportedly runs Android 17 on gfxstream; I could not open it (**unverified**).
- **Virtualization.framework.** No 3D for Linux guests and one scanout (Tug's `research/linux-gui.md`, section B).

### 2.2 The image is Waydroid's prebuilt LineageOS 20, untouched on disk

System `lineage-20.0-20260927-VANILLA-waydroid_arm64_only-system.zip` (733 MB) and vendor `lineage-20.0-20261022-MAINLINE-waydroid_arm64_only-vendor.zip` (77 MB), from Waydroid's OTA feed. The `arm64_only` build, not `arm64`: Apple silicon cannot run 32-bit ARM code at all, so the plain arm64 image's second, 32-bit zygote would be dead weight. Tug's own changes (properties, microG, the patched `services.jar`) go in an overlay, so a new upstream image drops in.

Why this image:
- VANILLA has no Google apps. It is arm64, so Android apps run natively on Apple silicon with no translation.
- Its hardware composer (`android_hardware_waydroid/hwcomposer`) is a Wayland client. With `persist.waydroid.multi_windows=true` every Android task is its own `xdg_toplevel` with app id `waydroid.<package>`. With no GPU it uses `gralloc=default` and SwiftShader and hands frames over as `wl_shm` buffers (`create_shm_wl_buffer`), which Tug's compositor already takes.
- Its clipboard is the Wayland data device (`WaydroidClipboard.cpp`), which Tug's compositor already bridges to the Mac pasteboard.
- Its Mesa has `llvmpipe`, `virgl` and `zink`, the Vulkan drivers `swrast` and `virtio` (Venus), plus ANGLE (`android_device_waydroid_waydroid`, `BoardConfig.mk` and `device.mk`). That is the GPU path Tug's spike proved (`research/linux-gpu-spike.md`), so the GPU phase needs no new image.

Cost: Android 13 (API 33), four versions behind the user's AVD. Behaviour added in 14 to 17 (foreground service types, edge-to-edge enforcement, predictive back, 16K pages) still needs the emulator. Upgrade path, phase 6: a LineageOS 21 or 22 Waydroid image (WayDroid-ATV publishes LineageOS 21 builds, arm64 **unverified**), or a build of our own, which needs an x86-64 Linux builder with about 300 GB of disk.

### 2.3 A stripped launcher, not Waydroid's tools

The product runs no Waydroid Python, LXC, D-Bus or dnsmasq. Tug's agent does what Waydroid's `lxc.py` and `container_manager.py` do, and nothing else:
- mounts binderfs and binds `binder`, `hwbinder` and `vndbinder` into the container;
- mounts the system and vendor images read-only, the overlay on top, and `/data` from a folder on Tug's data disk;
- writes the properties file (`waydroid_base.prop` today);
- runs `/init` with runc, with the capabilities and seccomp profile from Waydroid's `config_base`, `config_4` and `waydroid.seccomp`;
- gives it a veth pair with NAT, so Android sees `eth0`, and publishes adbd's port to the Mac.

Phase 0 uses stock Waydroid inside a privileged container, only to prove the kernel, image, windows and adb before any of this is written.

### 2.4 Windows go through Tug's compositor and window host as they are

Android's hardware composer connects to a Tug app session's Wayland socket like any Linux program. Software rendering first: on an M4 Pro, normal app UI (lists, forms, typing) at 60 fps is the bar, measured in phase 0. Games and video are the GPU phase.

Dock icons: a Tug session has one Mac window host process, and Waydroid draws every Android app through one Wayland connection. So phase 1 shows every Android window under one "Android" Dock icon. Phase 2 gives each Android app its own Mac app by letting a window host claim the windows of one app id in a shared session (a small protocol addition), so the session and Android stay single.

### 2.5 Google Play services: microG with restricted signature spoofing

An app finds Play services by checking that `com.google.android.gms` is signed with Google's certificate. Any stand-in, microG or a mock of our own, only passes if the framework reports that certificate for it. Waydroid's patches had microG spoofing up to Android 11 (`base-patches-30/frameworks/base/0007-core-Add-support-for-MicroG.patch`) and have none for Android 13 (`base-patches-33`), so the VANILLA image most likely cannot spoof. Phase 0 checks with `pm list permissions | grep FAKE_PACKAGE_SIGNATURE`.

The fix is to patch `services.jar` from the image once, at image install time, with the restricted patch (only microG's packages may spoof, and only with the permission), as `haruka` does with DexPatcher for API 34, and drop its stale `oat` files. microG then gives: `GoogleApiAvailability` says available, Firebase Cloud Messaging tokens and pushes through microG's real check-in, Maps through microG's MapLibre backend, location from a fixed point we set. Not covered: Play Integrity and SafetyNet, Google Sign-In, in-app billing and in-app updates. Our own stubs come only where the user's app needs one microG does not answer.

### 2.6 A device for development

- `ro.debuggable=1` and `ro.adb.secure=0`, so `adb root` works and no authorization dialog appears. Waydroid sets the opposite for safety. This device is a developer's.
- adbd listens on TCP 5555 in Android. Tug publishes it on the Mac's 127.0.0.1 at a port clear of the emulator's 5554 to 5585, and `tug android start` runs `adb connect` when `adb` is on the path.
- `/sdcard` stays inside Android. Sharing `/Users` with Android is phase 4.

### 2.7 Memory: pay for the app, not for a phone

The emulator gives a VM a fixed amount of RAM (`pb_kiosk`: 3 GB), fills it with its own kernel, page cache, Google Play services and the Play Store, and is slow to hand it back. Phase 0 measures how much of that the Mac really pays.

Removed by the design:
- No second kernel or VM. Android shares Tug's VM, which Docker already pays for.
- Memory Android frees goes back to the Mac in 128 KiB blocks within seconds, through Tug's free page reporting (README, "Memory").
- No Google apps and no Google Play services. microG is one process.
- No 32-bit zygote (2.2).

Stripped on top, in phase 1, each measured before and after:
- Persistent processes a development device never uses: telephony, Bluetooth, NFC, secure element.
- The stock apps: launcher, dialer, messaging, contacts and calendar apps, gallery, music, email, browser, camera, print spooler, live wallpapers. Android needs a home activity to finish booting, so the helper of phase 2 brings an empty one; the Mac's launchers replace the app drawer.
- Android's cache of stopped apps (`max_cached_processes`): one app under test needs a handful, not dozens.
- The on-screen keyboard: to Android the Mac keyboard is a hardware keyboard, and a text field takes its keys without an input method. Checked against apps that call the input method themselves.
- Android Go mode (`ro.config.low_ram`) only as a switch, off by default: it shrinks caches, but `isLowRamDevice()` turns true and apps change behaviour, so the device would stop testing what a phone does.

The floor: no app runs without `system_server`, zygote with its preloaded classes, SurfaceFlinger, `servicemanager` and a few HALs. My estimate, until phase 0 measures it, is 250 to 400 MB. So a 300 MB app costs about 550 to 700 MB in all, not 300. Going under the floor means running apps without Android, as Android Translation Layer does (a reimplementation of Android's APIs on GTK, like Wine). It cannot run a real app with Firebase and would not test what a phone does. Rejected.

Window pixels: with software rendering each window's buffers sit in RAM. A 1200x2000 pixel window is 9.6 MB a buffer, up to three in flight, plus one copy each in the compositor and the Mac window host: about 50 MB per open window. GPU rendering (phase 5) moves them out of the guest but not out of the Mac's unified memory.

Target for the phase 1 gate: Android idle costs at most 400 MB of the Mac above Tug alone, and an open app costs its own memory plus its window on top of that. Phase 0's breakdown says whether 400 is reachable; if not, the gate moves to the measured floor plus 10 percent, with the reason written here.

**What phase 0 found (2026-12-15, `bench/android-spike.md`).** Idle Android cost the Mac 1,176 MB above Tug alone (1,658 MB against 482). Android's own "Used RAM" was 986 MB, against 2,541 MB for `pb_kiosk`, whose qemu process had a 3,840 MB footprint. Disabling 27 packages saved nothing. The memory sits in drawing, not in apps:
- Android's display was the Mac screen at Retina size, 3024x1898 (5.7 million pixels). Every layer SurfaceFlinger keeps and every app SwiftShader draws for is that big: launcher3 159 MB (91 MB of it SwiftShader's native heap), SurfaceFlinger 154 MB, SystemUI 109 MB, Settings 93 MB, against 127 MB for `system_server`.
- The Mac paid about 450 MB more than the guest's "used" memory: 535 MB of guest page cache, mostly the Android image read through a loop device on the virtiofs share, plus pages the guest freed that had not come back yet.

So the levers, in order of size:
1. A phone-sized display instead of the Mac screen: 1080x2400 is 2.6 million pixels, 45 percent of what phase 0 drew. Every Android window is phone-sized, as on a phone and in the emulator.
2. No SystemUI. Its status bar and navigation bar have no use in a Mac window. Notifications go to the Mac in phase 4.
3. A home activity that draws nothing, instead of launcher3 and its wallpaper. Phase 0 showed that with launcher3 merely disabled, Settings' `FallbackHome` takes its place and its memory.
4. Daemons a development device never uses, stopped by `init` overrides in the overlay instead of `pm disable`, which persistent packages such as `com.android.phone` undo at boot.
5. On Tug's side: the images on the data disk (virtio-blk) instead of a loop device on virtiofs, and the guest's page cache of them dropped after boot, as the GPU spike does for its game image.

My estimate after all five, to be measured: Android idle at 500 to 700 MB of the Mac. The 400 MB target stays as the goal; phase 1a measures each lever and replaces the target with the floor it finds.

**What phase 1a found (2026-12-15, `bench/android-phase1a.md`).** All five levers together halved Android: Used RAM idle from 1,063 to 505 MB, the Mac from 2,091 to 1,301 MB, about 800 MB above the empty VM's 502. The 400 MB target is not met. What is left, biggest first:
- The guest's page cache of the Android images, 210 to 420 MB. Dropping it does not hold: it was back at 421 MB 140 s later, because running processes map those files (`.so`, `.dex`, the ART boot image).
- Memory Android already freed that the Mac never got back: the Mac number swung by up to 500 MB between runs, and one `compact_memory` returned 510 MB. The cause, read in `guest/agent/cmd/tug-agent/memory.go`: compaction runs again only after free memory has scattered `compactionGrowth` (64 MB) past the level the last run left, and a run while Android boots sets that level high. A Tug bug that costs Docker workloads too.
- Android's own processes, about 350 MB: `system_server` 95, SurfaceFlinger 89, the empty home 48 (an activity process that never draws), the media provider 36, the composer 16, the network stack 15.
- Kernel slab and page tables, about 93 MB.

So the next memory work is on Tug's side, not Android's:
1. Compaction that does not get stuck: run it once free memory is quiet and scattered beyond a fixed amount, whatever an earlier run left.
2. The image's file pages out of guest RAM: the system and vendor trees on a virtio-fs share with DAX, which Tug already uses for app window frames, so Android maps those files straight from the Mac's file cache. The Mac can drop clean file pages under pressure and read them again, so they stop counting as memory the VM holds. Unverified: whether macOS leaves those pages out of tugd's footprint, and whether Android runs from a tree on virtio-fs (owners, modes and file capabilities of its binaries).

**Shared VM or its own VM.** Decided 2026-12-15 (lead): Android shares Tug's VM, because memory is the first goal and a second VM costs its own kernel and base. The risk is a kernel crash from Android taking Docker's containers down with it. Tug's default `diskFlush` is `fsync`, so such a crash costs a restart, not committed data (README). An Android VM of its own comes back with 16K pages (phase 6), which Docker cannot share.

### 2.8 Android like a browser tab

The goal, raised by the user on 2026-12-15: almost no memory per Android, a new one as fast as a tab opening in Rook, and several at once to test projects side by side.

What is possible. The first Android carries its core (`system_server`, SurfaceFlinger, zygote, about 350 MB after phase 1a); that is the floor of any real Android, and the floor work goes on. Every Android after it can share almost everything with the first, as browser tabs share one browser:
- **Read-only files once.** One mount of the system and vendor images in the VM, bound into every instance, so the page cache of their `.so`, `.dex` and ART boot image files is one copy for all (or none in the guest, with phase 1c's DAX share). A loop device per instance would cache them once per instance.
- **Equal memory once.** Kernel samepage merging (`CONFIG_KSM`, already on) folds identical anonymous pages into one: every instance's zygote heap after preload, and much of `system_server`'s start state. Since Linux 6.4, `prctl(PR_SET_MEMORY_MERGE)` on a process marks all of its memory mergeable and is inherited across fork, so setting it on each instance's `/init` covers every Android process. Its cost is `ksmd`'s CPU, measured in phase 1d.
- **No CPU when idle.** An instance with no window is frozen through the cgroup freezer (`CONFIG_CGROUP_FREEZER`, on) and thawed in milliseconds.

Three ways to get "several emulators", cheapest first:
1. Different projects are different apps in one Android, each in its own Mac window (phase 2). The cost is the apps.
2. The same app twice (two users chatting) is a second Android user or a work profile in the same instance; the app's data and accounts are separate, the system is shared.
3. Separate devices (other settings, a clean state, isolation) are separate instances sharing files and pages as above.

Speed. In a running Android an app started cold in 186 ms (phase 0). A new instance comes from a spare: Tug keeps one instance booted and frozen, hands it out on request (thaw plus the first window), and boots the next spare in the background. A cold boot (11 s after phase 1a) happens only when no spare is ready.

Targets: an extra instance costs at most 100 MB of the Mac while idle and frozen; a new instance shows its first window in under 1 s from a spare; an app opens in under 300 ms.

Research results, 2026-12-15 (`/Users/kratos/hehe/tug-android-research/windows-ksm-boot.md`, from source reading, nothing run yet):
- `PR_SET_MEMORY_MERGE` survives fork and exec in 6.18, so one wrapper before runc covers every Android process. ART relocates its boot image to a random address in each zygote, which defeats merging across instances; `dalvik.vm.extra-opts=-Xnorelocate` turns that off at the cost of ASLR for the image.
- A new instance must start from a copy of a `/data` that has booted once on the same image: first boots took 36 s, and 81 s after a package change, against 11 s. The package cache is wiped when `/system/framework` gets a newer mtime, so image files keep their mtimes.
- Frozen instances can be pushed into zram with `memory.reclaim` on their cgroup. Tug's kernel has zram, but only the LZO compressor; LZ4 or zstd needs a kernel rebuild. No measured ratio for Android memory yet.
- Several apps at once (phase 2): freeform tasks with bounds equal to the whole display, and `persist.wm.debug.caption_on_shell=true`, which stops apps drawing Android's caption because SystemUI, which would draw it, is gone. One display per task does not work: Waydroid's composer handles only the primary display.
- Home in `system_server`: possible, since the image is signed with AOSP's public test keys, but a crash in it restarts all of Android. Kept as a last lever, not planned.
- Waydroid's Python services are not needed to boot. Without them Android loses Mac notifications, user-unlocked and package events, and stopping when it reboots itself; the notification service must be registered before `system_server` starts.

Play services, revised the same day. A stub of our own is the default, not microG: a package named `com.google.android.gms`, made to look Google-signed through the restricted spoofing patch of 2.5, that tells apps Play services is present and current, hands out fake FCM tokens, delivers FCM messages that `tug android push <instance> <package> <json>` sends (the `com.google.android.c2dm.intent.RECEIVE` broadcast that Firebase's service handles), and gives a fixed location. It holds no memory until an app calls it. No real push system, decided by the user on 2026-12-15: a developer sends each push while testing with `tug android push [instance] <package> '<json>'`, whose JSON is an FCM HTTP v1 `message` body, so a backend's payload can be pasted as it is. microG stays an option only for maps.

## 3. Architecture

```
Mac                                                   Shared Tug VM (libkrun, Tug kernel + binder)
+-------------------------------+                     +------------------------------------------------+
| tugd                          |-- agent.sock ------> tug-agent                                       |
|  boots VM, ports, sessions    |   android start/stop |  binderfs: binder, hwbinder, vndbinder        |
|  publishes 127.0.0.1:<adb>  <---- port forward -------  runc "android": /init, veth eth0, NAT          |
+-------------------------------+                     |   system.img + vendor.img (ro) + Tug overlay   |
                                                      |   /data on the data disk                       |
+-------------------------------+                     |   hwcomposer.waydroid  -- Wayland client --+   |
| Tug Linux App (window host)   |<== gui.sock =========  tug-compositor (one session "android") <--+   |
|  NSWindow per Android task    |   pixels, input,    |   xdg_toplevel per task, app id waydroid.<pkg> |
|  input, clipboard, sound      |   clipboard         |  PulseAudio (VM root) <-- Android audio HAL    |
+-------------------------------+                     +------------------------------------------------+
 adb / Android Studio on the Mac --> 127.0.0.1:<adb> --> adbd in Android
```

## 4. Phases

Hours are agent-hours of building; testing adds about a third.

### Phase 0: spike, nothing for the product (6 h)

Prove the chain with stock Waydroid before writing a launcher. Runs on a hand-started tugd with `TUG_HOME=~/.tug-android`, never on the installed Tug, which holds the user's development databases.

1. Kernel: `guest/kernel/tug.fragment` now builds in binder and binderfs, `CONFIG_SW_SYNC` (Waydroid's composer makes its fences on a `sw_sync` timeline, `hwcomposer.cpp`) and the system dma-buf heap. Build it, check `/proc/filesystems` lists `binder` and `/sys/kernel/debug/sync/sw_sync` exists.
2. In a privileged container on that tugd (Ubuntu 24.04, `waydroid` from repo.waydro.id, `lxc`, `dnsmasq`, D-Bus), `waydroid init` with the VANILLA arm64 system and MAINLINE vendor above, then a session on a Tug app session's Wayland socket with `multi_windows` on.
3. Windows open on Stage's desk, never on the user's screen. tugd opens window hosts itself with `open -n -a`, so the spike adds an environment switch for hand-started tugd only that leaves opening the host to the tester, who opens `Tug Linux App.app --args --session <id>` through Stage.
4. Measure and record in `bench/android-spike.md`:
   - container start to `sys.boot_completed`, and to the launcher window;
   - memory of the VM on the Mac before Android, at idle after boot, and with one app open, with `dumpsys meminfo` and the VM's `/proc/meminfo` at the same moments: a table of where Android's memory goes, biggest first;
   - if time allows, one slimming pass (2.7) and the same numbers again;
   - an app's window open, a list scroll and typing, by frames counted in the compositor and host CPU;
   - from the Mac: `adb connect`, `adb install` of an F-Droid APK, `am start`, `logcat`;
   - whether `FAKE_PACKAGE_SIGNATURE` exists;
   - the same boot and memory numbers for `pb_kiosk` with `-no-window`, cold and from its snapshot.

Gate: Android boots, an Android app window shows through Tug's window host and takes clicks and keys, and `adb install` works from the Mac. If boot or windows fail on Tug's kernel, the fallback is Waydroid's own kernel options list, read against `config-arm64`.

### Phase 1a: small Android, right windows (12 h)

On phase 0's setup (stock Waydroid in a privileged container on the dev tugd), so the results do not wait for the runtime.
- The five levers of 2.7, applied one at a time, each with `dumpsys meminfo`, the VM's `/proc/meminfo` and the Mac footprint at idle and with one app open.
- Windows: each Android app its own Mac window, the size of its task (phone-sized by default), with no Android caption bar and no white padding around it, and the input method inside the app's window rather than in a window of its own. Phase 0 showed every window at the full display size with the app floating in it, and a new Mac window at each title change.
- Scrolling at the phone-sized display, against phase 0's 51 fps at 3024x1898.
- Whatever the overlay needs (properties, `init` overrides, the empty home) lands as files in `guest/android/overlay/`, so phase 1b ships it unchanged.

Gate: the measured floor, each lever's saving, and an app in a phone-sized Mac window with nothing around it.

Result: met for windows of one app at a time, not for memory (see 2.7). Several apps at once is broken: a fullscreen task hides the one below, and Waydroid then drops its window, so opening a second app closes the first app's Mac window. That moves to phase 2.

### Phase 1c: memory on Tug's side (10 h)

The two Tug-side items at the end of 2.7: compaction that does not get stuck (Tug-wide, measured on a Docker workload as well as on Android), and the Android images' file pages served through a DAX share instead of guest page cache. Gate: the Mac's cost of idle Android within 100 MB of the guest's own used memory, settled within 90 s, and the page cache item gone from the guest.

### Phase 1b: the stripped runtime in Tug (20 h)

- `guest/android/`: fetch, check (SHA-256 from the OTA feed) and unpack the two images onto the data disk; the overlay with our properties.
- `tug-agent`: an `android` runc bundle built from 2.3, binderfs, veth and NAT, start, stop, state; it opens the Android app session on the compositor and keeps it while Android runs.
- `tugd` and `tug`: `tug android start | stop | status [--json] | shell [-- cmd] | logcat`, adb port published, `adb connect` on start, status in `tug status --json`.
- Tests through `tug android` on the dev tugd: start, stop, start again with `/data` kept, an app installed in one boot still there in the next.

- The overlay from phase 1a, and the images on the data disk with their page cache dropped after boot.
- Android frozen (cgroup freezer) while it has no window, so it uses no CPU between uses, and stopped after a while with no window to give its memory back, as the VM stops when idle.

Gate: `tug android start` to a usable window in under 10 s with the VM up (phase 0: 12 to 15 s from session start through Waydroid's tools; the emulator cold-booted in 11.5 s), the memory floor of phase 1a, and Android Studio lists the device and runs and debugs an app on it.

### Phase 2: Android apps as Mac apps (16 h)

- A small helper run in Android with `app_process` (the way scrcpy's server runs, no APK to install) lists launcher activities and writes each icon as a PNG, and later carries clipboard extras and intents.
- `AppShims` writes `~/Applications/Tug Apps/<Name>.app` per launcher activity, with its icon; installing or removing an app updates them.
- The window host claims the windows of one app id in the shared Android session, so each Android app has its own Dock icon and menu bar name. Opening a launcher starts Android if needed and runs `am start`.
- Several apps open at once, each in its own Mac window (phase 1a found the second app closes the first's window). Two routes to weigh: freeform tasks at phone size with Android's caption bar suppressed, or one Android display per task. The choice is written here before building.
- Small window faults from phase 1a: transparent parts of a window (around a permission dialog) show white, because the host gives the window an opaque background; Settings scrolls at 51 fps at any display size, cause not found.

Phase 2 result, first part, 2026-12-16 (branch `feat/android-runtime`, `bench/android-phase2.md`, runs): route 1, freeform tasks the size of the phone display. A freeform task does not hide the tasks below it and Waydroid's SurfaceFlinger patch keeps sending covered layers to the composer, so three apps (Settings, Settings search, the LineageOS logo) had three Mac windows at once, each 540x1200 points with no caption and nothing around the app. Three pieces, no HAL change: `persist.wm.debug.caption_on_shell=true` (this image has no WM Shell, so nobody draws the caption), `/vendor/etc/display_settings.xml` making display 0 freeform (a fullscreen task would hide every other app), and a wrap of `TaskLaunchParamsModifier.getTaskBounds` in the patched `services.jar` that gives a new freeform task the whole display (Android's default is 577x1080 px, and an app that starts its own next task bypasses any launcher-side bounds). Route 2, one display per task, was dropped: a task on a second display ran but got no window, because the composer reads only the primary display (`hwc_prepare` and `hwc_set` take `displays[HWC_DISPLAY_PRIMARY]`). Input, second part, same day: clicks and typing reach the window you use. Every app covers the display, so Android gives a click to its top app in layer order, and Android 13 assigns no layers when `setFocusedTask` (Waydroid's raise on keyboard focus) moves a task, leaving that to an app transition it never starts. Two wraps in the patched `services.jar` fix it: layers on every reorder (`DisplayContent.layoutAndAssignWindowLayersIfNeeded`), and `setFocusedTask` returning only once input has the new order (`syncInputTransactions`); Waydroid calls it synchronously from the same thread that then handles the click. The compositor gives a Waydroid window focus again on each press, so a raise Android made by itself does not leave clicks in the wrong app; the first part's 100 ms hold is gone and Linux sessions are as before. With three apps open, 10 of 10 alternating clicks landed in the window clicked, 15 to 42 ms from raise to press; typing reached the search window; closing one window (Window > Close, new in the host, plus two host crash fixes) left the other two working. Settings' cold open to its window 0.38 to 0.39 s (phase 1d: 0.32 s on the old disk, not rerun the same day); each extra app 140 to 237 MB of Mac memory with the window host. Not run: the old disk the same day, hand-out and thaw times, freeze with three windows, the GPU VM. Files hangs on open in this image (MediaProvider waits on the codec list), with or without phase 2. Third part, 2026-12-18: Android apps as Mac apps. A helper run with `app_process` (no APK) lists launcher activities with their icons as PNG; the agent runs it after boot and whenever `packages.xml` changes, and `AppShims` writes `Tug Apps/<Name>.app` for each, 2.0 to 2.1 s after `adb install` or `adb uninstall` returns. A session now takes several window hosts, each claiming an app id (`waydroid.<package>`), so Settings and a test app opened from their launchers ran as two Mac apps with their own names and icons; a launcher asks tugd for `android open`, which boots Android if needed and runs `am start` once its host has claimed the app. Launch to first window 0.19 to 0.24 s with the app's process cached, 0.37 to 0.45 s cold; the helper 0.90 to 0.93 s per refresh; each Android app's window host 37 to 47 MB. Linux launchers work as before. Not done: transparent parts still show white; the host tugd opens for an app id nobody claimed was not exercised. Cost against phase 1d, 2026-12-18, new disk against the pre-phase-2 disk on the same dev tugd and day (`bench/android-phase2.md`, "Cost against phase 1d"): freeform costs no open time seen (Settings' cold open median 0.41 s new, 0.40 s old, ten old runs 0.29 to 0.42 s), thaw 0.47 against 0.50 s, hand-out 0.64 against 0.59 s (inside the spread), idle Mac memory about 27 MB over the old disk with the Mac's state matched (81 MB swing on the old disk alone), and a freeze and thaw with three windows open kept all three windows with 4 of 4 clicks landing in the right app and no extra Mac memory over a frozen idle instance (816 against 826 MB). The runs were on battery, so absolute figures are not comparable with phase 1d's (hand-out 0.47 s there).

Phase 1b result, 2026-12-15 (branch `feat/android-runtime`, `bench/android-phase1b.md`, runs): `tug android start|stop|freeze|thaw|list|shell` without Waydroid's tools, several named instances on one shared image mount, KSM set on every Android process through a wrapper before `/init`. Boot to `sys.boot_completed` 9.9 to 10.1 s, first window 10.2 to 10.4 s, thaw to a window 0.61 s. One instance idle: Mac 1,262 to 1,383 MB, Used RAM 368 to 500 MB. Each extra instance: 420 to 540 MB idle, 230 to 350 MB frozen with KSM settled (184 MB merged across two); freezing frees no memory. Not yet: golden `/data`, spares, adb across a freeze, Waydroid's binder services (notifications, package events).

Phase 1c result, 2026-12-15 (branch `feat/android`, `bench/android-phase1c.md`, runs unless marked): Android's system and vendor trees served from an `android` DAX share (4 GiB window) cut idle Android's Mac cost to 610 to 650 MB above the empty VM, from 800 (Mac 1,109 to 1,150 MB against 1,301 to 1,324). Mapped DAX pages are not charged to tugd (a 512 MiB file read through DAX: footprint +5 MB, against +522 MB without DAX) and macOS's wired memory did not grow; that macOS evicts them under pressure is not tested. DAX reads needed a libkrun fix (patch 0026). Compaction no longer sticks after a busy boot (unit tests; the stuck case itself not rerun). Gate missed: the Mac settles at about 195 MiB above the guest's used memory, 130 of it the page cache of Tug's own mapped binaries. Before the agent change (`4dfa575`: compaction floor and `drop_caches` in quiet minutes) goes to `integration/stable`, it needs more Docker rounds: one round each showed the dev stack settling 187 MB higher after the change, not yet told apart from noise. The runtime (phase 1b) still loop-mounts the images; it moves to the DAX tree when the branches merge.

Merged branch, 2026-12-16 (`bench/android-merged.md`, runs): `tug android start` now takes /system and /vendor from the `android` DAX share when tugd offers it, and loop mounts the images otherwise (`1787627`). One idle instance plus the runtime's frozen spare, 100 s and one compaction: Mac 1,246 MB on the tree against 1,317 MB on the images, guest page cache 138 against 352 MiB, one run each. Two instances and the spare had one share mount and one root overlay on it. The gate is still missed: the Mac sat 180 MB above guest used.

### Phase 1d: instances like tabs (12 h, on phase 1b's runtime)

Two, three and five instances on one shared image mount, with and without KSM, frozen and thawed. Measure the Mac cost of each extra instance idle and frozen, `ksmd`'s CPU, thaw to first window, a spare handed out and the next one booted behind it, and a second user or work profile in one instance as the cheaper way to run one app twice. Gate: the targets of 2.8.

Phase 1d, first pass, 2026-12-15 (branch `feat/android-runtime`, `bench/android-phase1d.md`, runs; stopped for the night): one idle Android 1,078 to 1,096 MB on the Mac. An extra frozen instance 51 MB in one run, 105 in another: at the 100 MB target, not safely under. macOS does not compress a frozen instance on its own; zram with LZO-RLE does, 4.1 to 4.3 to 1, after the freeze pages out every mapping (without that, 225 MB). KSM with `-Xnorelocate` and a fast first minute saved 690 MB at 40 s with two instances and a spare (ksmd 4 to 12 percent of a core for that minute). Golden `/data` (12.6 MB, plain copy) boots in 10.6 s, no faster than empty. The frozen spare is built and tested, not timed. adb across a freeze did not fail in four tries. The agent sets `vm.swappiness=0` VM-wide so Docker's containers never swap; review that with the compaction change. Still to measure: an extra idle instance, a spare to first window, thaw from zram, KSM without `-Xnorelocate`, zstd.

Phase 1d run 5, 2026-12-16 (merged tree, `bench/android-phase1d.md` section 6, fresh VM per setup, runs): the reclaim now asks for a frozen cgroup's anon and shmem rather than all of `memory.current`, which took the last 20 MB a new spare kept (`122973a`), and zram uses zstd (`8ad2ae1`; 270 MB in 50 MB, against 62 to 72 MB with lzo-rle; Docker still runs). A frozen instance now holds 84 to 103 MB inside the VM, half of it kernel memory zram cannot take, and costs the Mac 66 and 114 MB in two paired runs: at the 100 MB target, not under it. Thaw from zstd to a window 0.39 s median. Clean Mac costs: one idle 1,198 to 1,269 MB, a second idle instance 345 to 416 MB more, one running and four frozen 2,333 MB, where the Mac paid about 410 MB of freed guest memory it did not get back. The adb port step works against a port another Tug holds (15665 reported and reached). The Play services stub passes on the runtime (availability SUCCESS, `getToken()`, stub gone 5 s after a call, notification shown for a push to a killed app) once the rootfs carries the patched `services.jar`, which is outside git.

Phase 1d run 6, 2026-12-16 (`bench/android-phase1d.md` section 7, fresh VM per setup, runs): the extra Mac cost of several frozen instances was freed guest pages sitting on the kernel's per-CPU free lists, which grew to 196 MiB on 4 CPUs after the bursts of frees a freeze and a spare kill cause, and which free page reporting cannot return because those pages never merge into free blocks. One kernel command line setting (`sysctl.vm.percpu_pagelist_high_fraction=10000`, `Sources/tugd/Machine.swift`) holds each list at the kernel's floor of 1 MiB per CPU and zone. One idle instance went from 1,226 and 1,308 MB to 1,140 and 1,149 MB, one running and four frozen from 2,105 and 2,277 MB to 1,655 MB (1,619 MB with handed-out spares), 118 to 129 MB per frozen instance against 220 to 242 MB. Thaw 0.46 s and hand-out 0.47 s medians, 0.45 and 0.44 s before; with the setting switched on and off in one VM the hand-out was 0.475 and 0.485 s, so the gap is not the setting. Docker on the same kernel: a 3 GiB fill went back to 1.8 GB footprint in about 14 s, twice; container start 0.1145 s both ways, a 2 GiB tmpfs fill 3.8 % faster and a four-way fill 3.6 % slower with the setting, inside the spread of six rounds. Not checked: more than five instances, more than 4 CPUs, database workloads.

### Phase 3: Google Play services, stub first (12 h)

The stub of 2.8 and the spoofing patch of 2.5, then microG as an option. Prove with a test app: `GoogleApiAvailability` says success, `FirebaseMessaging.getToken()` returns, a message from `tug android push` reaches its `onMessageReceived`, and the stub process is gone again when idle.

Result, 2026-12-15 (branch `feat/android-gms`, `bench/android-gms.md`): met, in runs. Spoofing through a DexPatcher patch of the image's `services.jar`, with its odex hidden (system_server PSS 132 to 150 MB with the stock odex, 108 to 117 MB without; its CPU without the odex not measured). A 9 KB `com.android.vending` stub is also needed. Pushes reach the app in the foreground and with its process killed, notification messages show in the shade, a force-stopped app gets a one-line refusal. The stub costs 6.6 to 10.7 MB PSS during a call and has no process 5 s after. Location and maps fail with API_UNAVAILABLE and a missing maps class.

`tug android push [instance] <package> '<json>'`, 2026-12-16 (`e1b7040`, `bench/android-merged.md`, runs in Tug's runtime): tug to tugd to the agent, which runs the stub's `PushReceiver` broadcast in the instance through `runc exec`. Foreground: `onMessageReceived` with the data, quotes intact. Process killed: sent, and Android started the app for it; the notification itself was not checked. Force-stopped: the one-line refusal, exit 1. Open: every Tug home gives the first instance adb port 15565, so a second dev tugd's `adb connect` reached another home's Android.

### Phase 3, earlier draft: Google Play services through microG (12 h)

- Patch `services.jar` with restricted spoofing at image install, drop its `oat` files, ship GmsCore, the Services Framework proxy and the Companion (FakeStore) in the overlay as privileged system apps with their permissions.
- Prove with a test app: `GoogleApiAvailability` returns success, an FCM token arrives and a push sent to it shows, a map draws, a fixed location arrives.

### Phase 4: daily-use polish (16 h)

Clipboard both ways (check what comes free), Mac keyboard layout, Cmd shortcuts, trackpad scroll and pinch, window resize as Android freeform resize, sound out, dragging an APK onto a window installs it, `/Users` shared into Android, a URL opened with `tug android open <url>`.

Phase 4 result, first batch, 2026-12-18 (branch `feat/android-runtime`, `bench/android-phase4.md`, runs unless marked): the clipboard needed nothing: the image's composer carries Waydroid's clipboard HAL, a `wl_data_device` client, so text copied in Android pasted on the Mac and the reverse through the existing bridge (text only). Cmd+A, C, V, X and Z worked as they were (Cmd is Ctrl). Cmd+W now stays with the Mac in an Android window and closes it (Linux windows still get Ctrl+W); Cmd+Q in a launcher's host already closed only that app. Android ignores the xkb keymap and reads its own layout, so the agent now sets Android's layout for the Mac's from each host's `hello`, through the `app_process` helper: German positions typed right, letters and shifted signs only, Option characters follow Android's PC layouts; a real non-US input source was not tried. A trackpad scroll in an Android session is now one touch dragged on Android, so lists follow the fingers and fling with Android's own momentum (Waydroid's wheel path made 64 dp jumps), and a pinch is two touches: Android saw both, a zoom was not seen as the image has no app that zooms. Scrolling a window behind raises its app first, and a key to the key window raises its app back, but the first key after that raise can be lost (Android moves input focus a few ms after `setFocusedTask` returns). Hover over a window behind no longer reaches Android's top app, not checked by a run. Transparent parts are not white: Waydroid's root buffer is transparent and the host's window clear (alpha 0 read through Stage); the white was a capture with nothing behind the window. Every result came through Stage and the host's debug socket, so a real trackpad, a real pinch and a real layout switch need the user's hands.

Phase 4 result, second batch, 2026-12-18 (`bench/android-phase4.md`, "Second batch", runs): the first key after a raise is no longer lost: the patched `services.jar` also wraps `WindowManagerService.reportFocusChanged`, and `setFocusedTask` returns only once the input dispatcher reports focus on the window the window manager chose (3 to 34 ms after the raise; 10 of 10 type-after-raise tries kept every first letter). Sound plays: Waydroid's audio HAL is ALSA's PulseAudio plugin reading `waydroid.pulse_runtime_path`, so the Android bundle binds the VM's PulseAudio client folder there, and a tone in Android showed as a `Waydroid` stream on sink `mac`; hearing it on the Mac was not checked. An APK dragged onto an Android window is installed by the host through tugd and the agent (`cmd package install` fed from the file), and its launcher appeared 2.3 s after the drag started; a real Finder drag was not run. `/Users` is in Android read-only at `/mnt_extra/mac` (init's own tmpfs hides `/mnt` and `/storage`, and `/sdcard` would be media-scanned); root reads it, apps see only what is world-readable on the Mac. `tug android open [<instance>] <url>` sends a VIEW intent; the image has no app for http, https, geo or content, so those exit 1 with a one-line reason, and a test APK taking https opened. Window resize was not built: see the choice below.

Window resize, the choice (2026-12-18, written before building): per-task bounds inside the shared display, not the display following the window. Several apps share one display, and Waydroid's composer turns a sized `xdg_toplevel.configure` into a new display size and a replug for every app. `am task resize` on a freeform task already works (Settings laid out at 1080x1400 px), but each task's Mac window is the whole display's root surface with the layers placed on it, so the Mac window does not follow. Left to build: the compositor sizing a Waydroid window by its layers, the host's live-resize end becoming a task resize through the agent (never a configure to Waydroid), and a display wider than the phone's 1080x2400 px for tablet sizes, whose buffer cost is not measured.

### Phase 5: GPU (spike 8 h, then decide)

Tug's GPU kernel (virtio-gpu with Venus), Android with `gralloc=gbm` and Mesa (or ANGLE on Venus), the compositor taking dmabuf buffers and reading them back as the GPU spike does. Measure against software rendering on the same scroll and a game.

First pass, 2026-12-15 (branch `feat/android-gpu`, `bench/android-gpu.md`, runs): Venus works inside Android on KosmicKrisp after a kernel patch that rounds blob sizes to the Mac's 16 KiB alignment (Android's vendor Mesa 26.0 does not ask for it). Nothing can allocate a GPU buffer yet: Mesa's GBM never starts Zink, the `minigbm_gbm_mesa` gralloc fails, SurfaceFlinger aborts. An idle Venus device costs 1.3 MB of the Mac. Software baseline on the GPU build: idle Android 1,009 MB, three apps 1,224 MB. Next: find where GBM stops; else a gralloc allocating Venus buffers directly, with ANGLE on Venus.

Second pass, 2026-12-15 (`bench/android-gpu.md`, runs, load 2.3 to 6.5): Android draws on the Mac's GPU. Three Mesa patches (GBM without kopper on Android, Venus offering dma-buf fds and Vulkan 1.4, host-visible memory for shared LINEAR images) let the image's own `minigbm_gbm_mesa` gralloc allocate; SurfaceFlinger and apps run on Zink over Venus, frames copied through the compositor. Against software on the same build: Settings cold start 83 to 167 ms against 186 to 286; frame time 5 / 7 ms (50th / 99th percentile) against 13 to 15 / 27 to 29; Settings scroll 6 percent of a core against 134, tugd 47 against 167; SuperTuxKart 60 fps (vsync) against 17, at a tenth of the CPU. Mac memory: +114 MB idle (Metal heaps 100 MB), even with three apps (1,699 against 1,724 MB, guest RAM 484 MB lower), +750 MB in the race (Metal 793 MB). Limits: Zink gives only GLES 2.0 (KosmicKrisp lacks `EXT_custom_border_color`); with Venus attached but unused the vendor Mesa picks virgl and SurfaceFlinger aborts, so software mode needs a VM without the GPU. Next: ANGLE on Venus for GLES 3, HWUI on Vulkan, GPU per instance in one VM.

Third pass, 2026-12-15 (`bench/android-gpu.md` round 2, runs): `ro.hardware.egl=angle` puts ANGLE on Venus under every app and SurfaceFlinger, OpenGL ES 3.1. Settings cold start 52 to 92 ms. SuperTuxKart at ES 3.1 with its full shader set holds 60 fps; Mac 2,192 MB and Metal 609 MB in the race (Zink at ES 2.0: 2,649 and 793). After the game is force-stopped Metal drops to 176 MB at once and tugd's footprint to about 1,190 MB within 60 s. Not done: HWUI on Vulkan, Settings scroll on ANGLE, software and GPU instances in one VM, the compositor's silent dmabuf warning.

Fourth pass, 2026-12-16 (`bench/android-gpu.md` round 3, runs in Tug's runtime, load 2 to 6, 54 to 65 % free): a VM with Venus boots every instance on ANGLE on Venus, apps on Skia over Vulkan; a VM without it boots software as before. Against software on the same build: app open (`am start` to Settings' window) 0.17 s against 0.32 s, under the 300 ms target; spare hand-out 0.34 s against 0.45 s; thaw from zram 0.28 s against 0.37 s. One idle instance costs 145 MB more on the Mac (1,153 against 1,008 MB). A frozen instance costs 377 MB against 128 MB, 297 MB of it Metal memory that zram cannot compress; with apps on Skia over Vulkan 228 MB, 162 MB of it Metal (one run), still twice the 100 MB target. Freeze and thaw work with GPU buffers alive. HWUI on Vulkan holds 125 MB less Metal than on ANGLE and starts Settings 11 to 13 ms faster, with even frame times (three pairs), so it is the default. Next: give a frozen GPU instance's Metal memory back.

Fifth pass, 2026-12-16 (`bench/android-gpu.md` round 4, runs): the frozen instance's Metal memory was not window buffers or app caches but one 128 MB KosmicKrisp heap that SurfaceFlinger's Vulkan device makes on its first flat-shaded draw, because ANGLE asks for GL's last provoking vertex and Metal has only the first. One prop, `debug.angle.feature_overrides_disabled=provokingVertex`, removes it: a frozen GPU instance costs 114 to 115 MB of the Mac (Metal 36 to 39 MB) against 239 MB (Metal 175 MB) before, under round 3's software 128 MB; an idle instance costs about 110 MB less too. Thaw to Settings' window stays at 0.21 s. Display off before a freeze adds 139 MB (the screen-off animation opens new GL contexts) and trimming apps frees 6 MB, so neither went in. Open: ANGLE GLES apps that rely on the last vertex for flat shading now get the first; KosmicKrisp's heap could instead be made smaller or grow on demand.

Sixth pass, 2026-12-16 (`bench/android-gpu.md` round 5, runs): round 4's prop broke flat shading for every GLES app. A native GLES test (`spike/android/gpu/flat/`, ANGLE on Venus, the driver a native binary loads here) read back 6 of 6 flat-shaded samples with the first vertex's colour instead of the last, across triangles, byte-indexed triangles, a strip and a fan; with the prop empty all 6 were right. Moving SurfaceFlinger's RenderEngine to Skia on Vulkan is not possible on Android 13, which has only GL backends. ANGLE also reads the override from `ANGLE_FEATURE_OVERRIDES_DISABLED`, so the GPU layer's `surfaceflinger.rc` now sets that variable for SurfaceFlinger alone and the prop is gone: apps draw right, and a frozen instance still holds no 128 MB heap (113 and 146 MB of the Mac in two runs, Metal 34 to 43 MB, against round 4's 114 and 115). Thaw 0.22 s, hand-out 0.32 s, open 0.16 s, within 10 % of round 4. Open: a GLES app with flat shading, fans or byte indices still makes a 128 MB heap while it runs (a growing heap in KosmicKrisp was not tried), RenderEngine's own pixels were not looked at, and no real GLES game was run.

### Phase 6: newer Android (later)

A LineageOS 21 or 22 image, or our own build. Decided after phases 1 to 4 are in daily use.

16K pages: left for later by the user on 2026-12-15, after hearing it needs an Android 15 or later image and either a second VM or every Docker image working on 16K. Estimated 2026-12-15 (lead, not measured). They buy speed, not memory: Google reports apps launching 3.16 percent faster on average and up to 30 percent for some, boot about 0.8 s faster, and slightly more memory used (Android Developers blog, July 2025). In Tug they would also return free memory to the Mac without the scattering 4K pages cause, since the Mac's own pages are 16K, but kernel samepage merging finds fewer equal pages at 16K, which works against 2.8. They need an Android 15 or later image built 16K-ready (WayDroid-ATV publishes a LineageOS 23.2, Android 16, arm64 build of 2026-03-02; its 16K readiness is **unverified**) and a VM of their own, because some arm64 Docker images assume 4K pages. One Android VM for every instance pays that VM's base once. First check, about 3 h: read the ELF alignment of that image's libraries, and boot Tug's guest kernel built with `CONFIG_ARM64_16K_PAGES` under libkrun.

## 5. Not in the first version

Play Integrity and Google Sign-In, the Play Store, camera, Bluetooth, telephony and SMS, x86-only apps (no translation layer; arm64 apps only).

## 6. Unverified

- Waydroid under LXC inside a privileged Docker container on Tug's kernel (phase 0 item 2).
- Android 13's user space on Linux 6.18; Waydroid users run newer kernels than Android's own GKI, so expected to work.
- How the hardware composer behaves when Tug's compositor offers no `linux-dmabuf` (it should fall back to `wl_shm` with `gralloc=default`).
- The size of SwiftShader's CPU cost for app UI at Retina scale.
- Whether WayDroid-ATV's LineageOS 21 has arm64 builds.

## 7. Sources

- Waydroid OTA feeds: https://ota.waydro.id/system/lineage/waydroid_arm64/VANILLA.json and https://ota.waydro.id/vendor/waydroid_arm64/MAINLINE.json
- Waydroid tools, `tools/helpers/lxc.py`, `gpu.py`, `data/configs/`: https://github.com/waydroid/waydroid
- Hardware composer, gralloc and clipboard: https://github.com/waydroid/android_hardware_waydroid
- Device tree (Mesa drivers, ANGLE, gralloc): https://github.com/waydroid/android_device_waydroid_waydroid
- Waydroid patches (microG up to Android 11 only): https://github.com/waydroid/android_vendor_waydroid
- WayDroid-ATV builds: https://github.com/WayDroid-ATV/waydroid-builds/releases
- microG signature spoofing: https://github.com/microg/GmsCore/wiki/Signature-Spoofing
- services.jar patch with DexPatcher: https://github.com/CrackerCat/haruka
- Tug's own: `research/linux-gui.md`, `research/linux-gui-plan.md`, `research/linux-gpu-spike.md`
