# Android on the Mac's GPU: spike

Branch `feat/android-gpu`, 2026-12-15. Plan: `research/android.md` phase 5. Dev tugd from this worktree, `TUG_HOME=~/.tug-android-gpu` (4 CPUs, 4096 MiB, subnet 192.168.236.0, `appSound` false, `TUG_NO_WINDOW_HOSTS=1`), adb on 15585. M4 Pro, macOS 27, on mains power. Another agent's dev VM ran at the same time, so load was 2.3 to 6.5 during these runs. Raw output in `bench/results/android-gpu/`.

**Result: Android draws on the Mac's GPU and shows in Tug's Mac windows.** SurfaceFlinger, every app and SuperTuxKart run on `zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro) (MESA_KOSMICKRISP))`, buffers come from the stock `minigbm_gbm_mesa` gralloc through Mesa's GBM, and Settings and a SuperTuxKart race were looked at in Stage screenshots of the window host. Three small Mesa patches did it, no new gralloc. Against software rendering on the same build: Settings scrolls with 6 % of a core instead of 130 %, frames take 5 ms instead of 14 ms, cold start halves, a 3D race goes from 17 to 60 fps, and memory costs about 100 MB more idle and about the same with three apps open.

## What was built

| Part | How | Output |
|---|---|---|
| KosmicKrisp | `spike/gpu/build-kosmickrisp.sh` (takes `SPIKE` and `OUT` like the other scripts) | `libvulkan_kosmickrisp.dylib` 8.9 MB |
| virglrenderer | `build-virglrenderer-fork.sh` (steamac's fork, 24 patches) | 1.8 MB |
| libkrun | `build-libkrun.sh` against the fork: Tug's 25 patches plus the steamac GPU set | linked into tugd in place of the stock one |
| Guest kernel | `guest/kernel/build.sh gpu`: binder, binderfs, sw_sync, dma-buf heaps, `ANON_VMA_NAME`, virtio-gpu | `Image-gpu` |
| tugd | `TUG_GPU=venus` calls `krun_set_gpu_options2(VENUS \| NO_VIRGL, 8 GiB)`; the driver comes from `VKR_VULKAN_DRIVER` | |
| Compositor | `zwp_linux_dmabuf_v1` for LINEAR 32-bit buffers, each mapped once and read like shm | unchanged in this round |
| Mesa for Android | `spike/android/gpu/build-mesa.sh`: Mesa main (the KosmicKrisp tree) with the NDK, Zink and Venus only, `android-strict=false`, plus `mesa-zink-gbm.patch`, laid over `/vendor/lib64` with `GPU=1` | 16 MB stripped |

## Where GBM stopped, and the fix (all from runs)

The earlier rounds got Venus working in Android (blob sizes rounded to the host's 16 KiB, `5b65539`) but no buffer could be allocated. A debug Mesa build, `gbmprobe` under strace and reading Mesa found three separate stops, one after the other:

1. **GBM never reached Zink.** For the driver name `zink`, Mesa's GBM asks for a kopper screen (`DRI_SCREEN_KOPPER`, `gbm_dri.c`). Android builds of Mesa leave kopper out: `src/gallium/frontends/dri/meson.build` compiles `kopper_stubs.c` when the platform is Android, and its `kopper_init_screen` returns NULL. That is why strace showed `libgallium_dri.so` loading and then nothing at all: no `libvulkan.so`, no sysfs reads. Android's own EGL does not hit this, because `dri2_detect_swrast_kopper` turns kopper off on the Android platform and EGL creates Zink through the plain DRM screen. The Linux spike never met it because Fedora's Mesa has kopper. Fix: GBM uses the DRM screen for Zink on Android (one line).
2. **Zink then refused Venus.** `ZINK: VK_KHR_maintenance5 required!`, and Zink's DRM screen needs `VK_KHR_external_memory_fd`. Venus built for Android caps itself at Vulkan 1.3 and filters extensions to Android's allow-list (`ANDROID_STRICT`), and it offers Android hardware buffers instead of dma-buf fds (`vn_physical_device.c`). The vendor's Venus 26.0.8 reported Vulkan 1.4, so it was built without strict mode. Fix: `-Dandroid-strict=false`, and Venus offers `KHR_external_memory_fd` and `EXT_external_memory_dma_buf` on Android too, next to the hardware-buffer extensions. After both, `gbmprobe` gets a `drm` device and a 1080x2400 buffer, and Android boots with SurfaceFlinger on Zink.
3. **The Mac window stayed black.** Android drew (its own `screencap` showed Settings), the compositor received three dma-bufs, but a CPU mapping of them failed with `EINVAL`: Zink put shared LINEAR images in device-local memory, so Venus made non-mappable blobs, and the compositor's `map_plane` failed (its `tracing::warn` goes nowhere, the compositor has no subscriber). Fix: on Android, a shared or scanout LINEAR image gets `HOST_VISIBLE | DEVICE_LOCAL` memory. M-series memory is unified, so this costs nothing in speed. After it, the compositor's dma-bufs map (`dmabuf_peek.py`, run in a privileged container with `pidfd_getfd`: every byte set, Settings' background colour `191c1e`), and the window shows Settings.

The three changes are `spike/android/gpu/mesa-zink-gbm.patch`; `build-mesa.sh` applies it to the Mesa tree when it is not yet applied.

Left as found: `have_EXT_custom_border_color` is missing on KosmicKrisp, so Zink gives OpenGL ES 2.0 only, as in the Linux spike. Android's UI is fine with it; SuperTuxKart falls back to its fixed pipeline. HWUI logs `Unable to match the desired swap behavior` and no 10-bit config; both are harmless here. Settings exits at once with `Device is not provisioned` on a fresh data volume in either mode; `settings put global device_provisioned 1` fixes it, and the measure script does it.

## Allocation route

No second route was needed: the image's own `minigbm_gbm_mesa` gralloc allocates through the patched GBM, and Waydroid's hwcomposer sends the buffers as LINEAR dma-bufs, which the compositor maps. ANGLE on Venus was not tried; Zink was already working. minigbm's own `virtgpu_virgl` and `virtgpu_cross_domain` backends were not needed (cross-domain also needs a host side that libkrun's rutabaga on macOS does not offer, see below).

## The third route, on paper only: gfxstream

gfxstream is the Android emulator's graphics path: the guest serializes GLES and Vulkan calls to the host, which runs them on its own GPU driver (on a Mac, through ANGLE and MoltenVK in the emulator). From reading only:
- **Host:** rutabaga in libkrun has `gfxstream` and `gfxstream_stub` features and a `gfxstream-vulkan` context type, but libkrun builds rutabaga with `virgl_renderer` only on macOS (`src/devices/Cargo.toml`). Tug would need the gfxstream host library built for macOS (AOSP `hardware/google/gfxstream`, plus aemu base libraries), linked into libkrun with the `gfxstream` feature, and a capset offered to the guest.
- **Guest, on this image:** none of it is there. It needs the gfxstream guest drivers: `libEGL_emulation`, `libGLESv1_CM_emulation`, `libGLESv2_emulation` and `vulkan.ranchu` (or Mesa's gfxstream guest Vulkan driver, in Mesa since 24.x), a gralloc that allocates host blobs for them (`minigbm` with its virtgpu backend, as Cuttlefish does), `ro.hardware.egl=emulation`, `ro.hardware.vulkan=ranchu`, and Waydroid's hwcomposer would still pass dma-bufs to Tug's compositor. All built against AOSP 13 for arm64 and laid over `/vendor` like Mesa here.
- **Why it might matter:** gfxstream passes GLES through, so apps would get GLES 3.x without Zink's ES 2.0 ceiling. Why not now: a second host renderer next to virglrenderer, and an AOSP build for the guest side, against three patches to Mesa.

## Windows

GPU-drawn frames reach the Mac window: Settings and a SuperTuxKart race (3D track, kart, sky) were seen in Stage screenshots of `Tug Android GPU Host.app` on Stage's desk. Both are copies through the compositor's shared canvas; nothing is zero-copy (the window host's footprint shows one empty IOSurface).

## Numbers

Same build and Android image in both columns. GPU: tugd with `TUG_GPU=venus`, `GPU=1`, release Mesa. Software: tugd without a GPU device (with the Venus device present but unused, the vendor Mesa picks virgl and SurfaceFlinger aborts), so Android picks `gralloc=default` and `egl=angle` on SwiftShader. Every point ran with the Mac window open through Stage. Mac memory is tugd's `phys_footprint`. Scripts: `spike/android/cpu.py`, `bench/results/android-gpu/snapshot.sh`, and `measure.sh`, which runs both (idle 60 s after boot, three Settings cold starts, one app 60 s, CPU idle and two scrolls of 10 s, three apps 60 s).

| | Software | GPU |
|---|---|---|
| `docker run` to `sys.boot_completed` | 18.3 s | 17.2, 17.7 s |
| Settings cold start, `am start -W` TotalTime | 286, 186, 197 ms | 167, 97, 83 ms (first pass 144, 88, 98) |
| Scroll, frames shown by the Mac window | 50.5, 50.7 fps | 50.6, 50.2 fps |
| Scroll, Settings frame time 50th / 90th / 99th (`gfxinfo`) | 15 / 19 / 29 ms, 13 / 20 / 27 ms | 5 / 7 / 7 ms, 5 / 6 / 8 ms |
| Scroll CPU, % of one core: Settings | 134, 130 | 6.3, 5.8 |
| SurfaceFlinger | 2.3, 2.2 | 2.5, 2.4 |
| composer | 2.5, 2.6 | 0.9, 0.9 |
| tug-compositor | 19.5, 19.5 | 20.8, 20.2 |
| tugd (all vCPUs plus host GPU work) | 167, 164 | 47, 46 |
| window host | 3.9, 4.0 | 4.3, 4.4 |
| Idle CPU, tugd | 3.0 | 3.4 |
| SuperTuxKart tutorial race, SurfaceFlinger frame rate | 17.0 fps, median 66 ms, p95 83 ms | 60.0 fps, median 16.7 ms, p95 16.8 ms |
| Race CPU: SuperTuxKart / tugd / compositor | 365 / 391 / 11 % | 10 / 75 / 24 % |
| Race renderer | ANGLE on SwiftShader, GLES 3.1 | Zink on Venus, GLES 2.0 (STK's fixed pipeline, so a simpler picture) |
| Mac memory, idle | 1,106 MB | 1,220 MB (first pass 1,208) |
| Settings open | 1,209 MB | 1,304 MB (first pass 1,277) |
| Settings, Files and F-Droid open | 1,724 MB | 1,699 MB |
| SuperTuxKart race | 1,903 MB | 2,649 MB |

Scrolling is capped near 50 fps by the window path either way (adb `input swipe` and the copy to the Mac), so the gain shows in frame time and CPU, not in fps. The race on the GPU sits at the 60 Hz vsync.

### Memory by part

| Part | Software idle / three apps / race | GPU idle / three apps / race |
|---|---|---|
| Guest RAM touched (`Untagged`) | 1,067 / 1,684 / 1,863 MB | 1,002 / 1,200 / 1,302 MB |
| Metal heaps on the Mac (`IOAccelerator (graphics)`): KosmicKrisp memory for Venus blobs, so every GPU buffer and texture, plus driver heaps | 0 | 100 / 240 / 793 MB |
| virglrenderer, Venus and KosmicKrisp objects (`Malloc Small`) | 4 / 6 / 4 MB | 38 / 49 / 49 MB |
| Owned unmapped graphics memory | 0 | 5 MB |
| IOSurfaces | 0 | 0 |
| Guest `AnonPages` | 430 / 750 / 1,011 MB | 404 / 526 / 518 MB |
| App PSS in Android, three apps: F-Droid / Settings / DocumentsUI / SurfaceFlinger | 379 / 250 / 131 / 114 MB | 193 / 135 / 125 / 57 MB |
| SuperTuxKart PSS (native heap) | 545 (463) MB | 120 (86) MB |

- The GPU path's fixed cost is about 145 MB on the Mac (100 MB of Metal heaps and 45 MB of driver objects with Android idle), and the guest touches 65 MB less, so idle Android costs about 100 MB more.
- Per app it saves memory: drawing on the CPU keeps textures and bitmaps in the app's native heap in guest RAM, which the GPU path moves to Metal and partly drops. With three apps the two come out even (1,699 against 1,724 MB). App PSS in Android halves.
- Guest-side GPU buffers have no separate line: a Venus blob's pages are Metal memory mapped into the guest, so they count once, under `IOAccelerator (graphics)`. Android's `dumpsys meminfo` shows `Graphics: 0` for every app on this gralloc, so per-app GPU memory was not split out; the Mac only gives the total.
- The race costs 750 MB more on the GPU than in software: 793 MB of Metal memory against 120 MB less guest RAM. SuperTuxKart uploads its track and kart textures, and nothing was done to make Zink or KosmicKrisp give memory back. Worth a look before games ship.
- This software rerun reads higher than the previous round's (idle 1,106 against 1,009 MB, three apps 1,724 against 1,224 MB; those are kept in `sw-*`, these in `rerun-sw-*`). The previous three-app point had DocumentsUI at 230 MB and F-Droid smaller; the cause was not looked into. The table compares runs from the same session.

## Zero-copy display: what it would take

Today's path: the guest compositor maps the Android buffer (Metal memory seen through the guest), copies it into the window's canvas in the DAX `frames` share, and the window host uploads that into a Metal texture. Zero copy needs:
1. Scanout buffers allocated as IOSurface-backed Metal memory by KosmicKrisp (the steamac KosmicKrisp patches start this for LINEAR images).
2. The guest compositor sends a virtio-gpu resource id instead of pixels: dmabuf fd to GEM handle (`DRM_IOCTL_PRIME_FD_TO_HANDLE`) to `VIRTGPU_RESOURCE_INFO`, in a new wire message.
3. tugd, which holds libkrun and virglrenderer, resolves the resource to its IOSurface and passes it to the window host.
4. The window host sets the IOSurface as the layer's contents; the buffer goes back to Android only after the host has shown the next frame, so the release has to travel back through the compositor.

That would remove the compositor's 20 % of a core while scrolling, now the largest CPU cost on the GPU path.

## Commits

- `621e35b` Take LINEAR dmabuf buffers in the compositor and read them like shm.
- `424b513` Give a dev tugd Venus with `TUG_GPU=venus`.
- `5b65539` Round virtio-gpu blob sizes up to the host's alignment.
- `e7c7709` Boot Android with `GPU=1`: Venus props, Zink override, Mesa for Android, probes.
- `68eea26` Let Android's GBM allocate on Zink: no kopper screen on Android, dma-buf fds from Venus, Venus at Vulkan 1.4.
- `7b3417d` Give shared LINEAR Zink images host-visible memory on Android.
- This file and the raw results.

## Round 2: ANGLE on Venus (2026-12-15, stopped early for the night)

`GPU=angle sh spike/android/run.sh` boots like `GPU=1` plus `ro.hardware.egl=angle` (`spike/android/gpu/angle.props`). Gralloc still allocates through the patched GBM on Zink; ANGLE draws through Android's Vulkan loader on `vulkan.virtio.so` (Venus). Raw output in `bench/results/android-gpu/angle/` and `angle-*`.

From runs:
- **ANGLE runs on Venus at OpenGL ES 3.1.** SurfaceFlinger's RenderEngine: `ANGLE (Apple, Vulkan 1.4.357 (Virtio-GPU Venus (Apple M4 Pro) (0x00000064)), venus-26.99.99)`, `OpenGL ES 3.1.0 (ANGLE 2.1.20440 git hash: 353815e0d958)` (`angle/sf-dumpsys.txt`, `angle/boot-logcat.txt`). Settings shows in the Mac window (`angle/settings-on-angle.png`, Stage screenshot), cold start 52 to 92 ms.
- **SuperTuxKart at GLES 3.1 on the GPU**: `IrrDriver: OpenGL version string: OpenGL ES 3.1.0 (ANGLE ...)` and it compiles its full shader set (`angle/stk-logcat.txt`); the tutorial race shows the full pipeline with motion blur (`angle/stk-race-angle.png`). Race: SurfaceFlinger 60.0 fps, median 16.7 ms, p95 16.8, max 17.3 ms; Mac window 60.6 fps; CPU STK 8.7 %, tugd 65 %, compositor 30 %, SurfaceFlinger 2.3 % of a core; Mac memory 2,192 MB (Metal 609 MB, guest `Untagged` 1,134 MB), STK PSS 107 MB. Load 2.2 to 3.3, 52 % free, swap 3.99 GB. Against Zink at ES 2.0 in round 1: same 60 fps, less tugd CPU (65 against 75 %) and 457 MB less Mac memory (2,192 against 2,649; Metal 609 against 793 MB). One run each, so read the memory gap with care.
- Boot to `sys.boot_completed` 17.6 s, as with Zink.

From reading only (strings in this image's `libEGL.so`, `libgraphicsenv.so` and `framework.jar`):
- Android 13 here has no `persist.graphics.egl`; the system driver comes from `ro.hardware.egl` alone, so with `angle` SurfaceFlinger, hwcomposer and every app use ANGLE.
- Per-app ANGLE (`settings put global angle_gl_driver_selection_pkgs/values`, `angle_gl_driver_all_angle`) loads ANGLE from an ANGLE APK found by the `android.app.action.ANGLE_FOR_ANDROID` intent (or `angle_debug_package`); the image has no such package, and `/vendor/lib64/egl/libEGL_angle.so` is not one. So SurfaceFlinger on Zink with apps on ANGLE needs an ANGLE APK; not tried. With everything on ANGLE working, it may not be needed.

Metal memory after a game: `after-game.sh` quits SuperTuxKart and samples tugd's `IOAccelerator (graphics)` every 15 s for 2 minutes; the ANGLE run is in `angle-after-game.txt`. On ANGLE the memory comes back as soon as the game quits: Metal 609 MB in the race, 176 MB right after `am force-stop`, 179 MB from 15 s on; tugd's footprint 2,047 to 1,474 MB at once and about 1,180 MB after 60 s (guest pages returned by free page reporting). Round 1's open question was on Zink; not repeated there.

## Next, in order

1. Repeat `after-game.sh` on Zink (`GPU=1`) for the round-1 793 MB case.
2. HWUI on Vulkan: `debug.hwui.renderer=skiavk` with `GPU=angle` or `GPU=1`, Settings scroll through `measure.sh`'s `cpu.py` runs, against Zink's 5 / 7 ms, Settings 6 %, tugd 47 %.
3. Measure Settings scroll on ANGLE the same way, so ANGLE can replace Zink for the UI too.
4. Software and GPU instances in one VM: hide `/dev/dri/renderD128` from the software container, or set `ro.hardware.egl=angle`, `ro.hardware.vulkan=pastel` and `ro.hardware.gralloc=default` while the device is present. Not started.
5. Compositor: send the failed dmabuf mapping to the error path the compositor already prints, with `cargo test`. Not started.

## Not done

- Luanti was installed but not run. Only SuperTuxKart's tutorial race was measured, about 10 s with the kart standing still at the start.
- Memory per app on the Mac side: Metal memory is one total for the VM.
- The compositor's lost warnings: it has no tracing subscriber, so a failed dmabuf mapping is silent. A one-line `eprintln` would have saved a round here.
- Zink's ES 2.0 ceiling (`EXT_custom_border_color` in KosmicKrisp) and Metal memory not returned after a game.
- Zero copy, above.

## Round 3: the GPU in Tug's runtime (2026-12-16)

Branch `feat/android-gpu` on the merged tree (`42e4535`). Dev tugd `TUG_HOME=~/.tug-android-gpu` (4 CPUs,
4,096 MiB, `TUG_NO_WINDOW_HOSTS=1`), Android from the DAX tree (a clone of `~/.tug-android/android`), the
`~/.tug-android-rt` dev VM and the installed Tug running beside it. M4 Pro, 24 GB, on mains power. Raw output in
`bench/results/android-gpu/runtime/`, each file with the load average and memory_pressure's free percent.

### Build

The GPU toolchain was rebuilt out of the session scratchpad into `/Users/kratos/hehe/tug-android-gpu-spike`
(`SPIKE` and `OUT=$SPIKE/out-fork` for `spike/gpu/build-virglrenderer-fork.sh`, `build-kosmickrisp.sh`,
`build-libkrun.sh`). pypi timed out over the hotspot, so the two venvs got the old ones' site-packages copied in
(same Python, same pinned versions). `otool -L` on `libkrun.dylib`, `libvirglrenderer.1.dylib` and
`libvulkan_kosmickrisp.dylib` names only the new folder, Homebrew's libepoxy and the system; `strings` finds no
`/private/tmp` in them, and `grep -rl /private/tmp build/` finds only a comment in libkrun's own test source. Then
`guest/kernel/build.sh` and `build.sh gpu`, agent, compositor, rootfs and `./build.sh`, all with
`BUILD_CONTEXT=tug-android-gpu`. `build/tug-gpu` is `build/tug` with the GPU `libkrun.dylib` and `Image-gpu`, started
with `TUG_GPU=venus VKR_VULKAN_DRIVER=$SPIKE/out-fork/lib/libvulkan_kosmickrisp.dylib`. The patched `services.jar`
(not committed) was copied from `~/hehe/tug-android`, built there from the same tree.

### What the runtime does now (`9adb38c`, `6485df8`)

When the VM has `/dev/dri/renderD128` and the root disk carries `/usr/share/tug/android/gpu`, the agent:
- adds the render node to each instance's `/dev`;
- lays `gpu/` over Android's root: Mesa for Android (`build/android/mesa`, put there by the rootfs build when it is
  built) and the rc that sets `MESA_LOADER_DRIVER_OVERRIDE=zink`, as `GPU=angle spike/android/run.sh` does;
- writes Waydroid's props for a render node (`ro.hardware.gralloc=gbm`, `gralloc.gbm.device`), with
  `ro.hardware.egl=angle`, `ro.hardware.vulkan=virtio` and `debug.hwui.renderer=skiavk`.

Without Venus nothing changes: no render node, software props. The choice is per VM, because the props file and the
layer are shared by every instance. No per-instance switch was added; it would need the props file and the layer per
instance and a flag through tug, tugd and the agent, more than a few lines. The abort of round 1 (a software
Android in a GPU VM picking virgl) came from Waydroid binding the render node and choosing Mesa; it cannot happen
here, because a GPU VM now always boots GPU instances. Not tried: a software instance in a GPU VM.

Checked in the runtime: SurfaceFlinger's `GLES: ... ANGLE (Apple, Vulkan 1.4.357 (Virtio-GPU Venus (Apple M4 Pro)
...)), OpenGL ES 3.1.0`, `getprop ro.hardware.egl` angle, tugd reported Settings' 540x1200 window. Pixels in a Mac
window were not looked at in this round (no window host); rounds 1 and 2 saw them through the same compositor path.

### Numbers, GPU against software

Same build, same home, a fresh VM for each column: software is `build/tug-gpu` without `TUG_GPU`, so the VM has no
GPU device. `spike/android/rt-phase1d.sh` steps `cost`, `open`, `handout`, `thaw`, run by one driver in that
order. Timings: 5 runs, median and range. The window poll runs every 50 ms.

| | Software | GPU |
|---|---|---|
| Empty VM, Mac (`hostMemoryBytes`) | 605 MB (load 3.6, 63 % free) | 645 MB (load 5.9, 56 %) |
| One idle instance, Mac, after 100 s and a compaction | 1,008 MB (load 4.2, 61 %) | 1,153 MB, Metal 176 MB (load 3.8, 63 %) |
| The same with the frozen spare behind it | 1,136 MB (load 6.2, 60 %) | 1,530 MB, Metal 473 MB (load 3.0, 62 %) |
| So one frozen instance costs | 128 MB | 377 MB, of which 297 MB Metal |
| Frozen spare inside the VM: cgroup, swapped to zram, zram's memory | 68 MB, 311 MB, 59 MB | 74 MB, 147 MB, 38 MB |
| Cold boot to `sys.boot_completed`, to Settings' window | 10.3 s, 10.7 s | 9.0 to 9.2 s, 9.2 to 9.4 s (3 boots) |
| App open: `am start` of Settings to its window | 0.32 s (0.31 to 0.33; load 3.2 to 4.0, 61 to 63 %) | 0.17 s (0.16 to 0.25; load 2.4 to 3.4, 59 to 62 %) |
| Spare hand-out: `tug android start <new>` to Settings' window | 0.45 s (0.43 to 0.49; load 2.7 to 3.8, 58 to 62 %) | 0.34 s (0.30 to 0.35; load 2.0 to 3.9, 55 to 61 %) |
| Thaw from zram (60 s frozen) to Settings' window | 0.37 s (0.36 to 0.47; load 3.5 to 4.6, 51 to 63 %) | 0.28 s (0.21 to 0.32; load 2.3 to 11.8, 54 to 62 %) |

- **App open meets the 300 ms target on the GPU**: 0.17 s against software's 0.32 s, and every GPU run is under it.
  The hand-out and the thaw gain about as much, since both end in the same Settings start.
- **A frozen GPU instance costs three times a software one.** 297 MB of the 377 MB is Metal memory on the Mac:
  Venus blobs (buffers, images, heaps) the frozen processes still hold. zram cannot compress it and macOS does not
  page it; the spare's guest pages compress as before (its swapped-out share is smaller because Metal-backed pages
  are not guest RAM). The frozen spare holds more Metal than the running instance idle (297 against 176 MB
  over the empty VM); it is frozen right after boot, so what it allocated while booting (the boot animation's
  surfaces among them, not checked) is still held. This misses phase 1d's 100 MB target for a frozen instance by far.
- One idle GPU instance costs 145 MB more than software (1,153 against 1,008 MB), as round 1 found under Waydroid
  (+114 MB); Metal is 176 MB of it.
- The GPU column ran with HWUI on skiagl, the default then. **With skiavk** (`runtime/gpu-skiavk/`, after the
  default changed; one run each, on a VM that had booted one instance before, so its empty line of 905 MB is not
  clean): one idle instance 1,257 MB with Metal 185 MB (load 2.4, 60 %), with the frozen spare 1,485 MB with Metal
  347 MB (load 2.4, 58 %). **A frozen instance then costs 228 MB, 162 MB of it Metal**, against 377 and 297 MB on
  skiagl: better, still twice the 100 MB target. App open on skiavk: 0.17 s (0.16 to 0.18; load 2.3 to 2.8, 44 to
  57 %), the same as on skiagl. Boot to Settings' window 9.6 s.

**Freeze and thaw with GPU buffers alive** (`runtime/gpu/freeze-open.txt`): Settings open, `tug android freeze`,
30 s, `tug android thaw`, two swipes: the same SurfaceFlinger and Settings processes, 50 frames rendered after the
thaw, the window still reported by tugd. The thaw step above also froze and thawed five times with SurfaceFlinger's
buffers alive. `screencap` from the shell segfaults (`virtio_gpu: driver missing`) on this gralloc; not looked into.

### HWUI on Vulkan (`runtime/hwui/`)

`debug.hwui.renderer` set in the running GPU instance, Settings force-stopped, then `spike/android/rt-hwui.sh`: 5 cold
starts (`am start -W` TotalTime), 10 s of `input swipe` with `dumpsys gfxinfo`, then the Mac after 100 s and a
compaction. Three pairs on one VM, Settings open at each Mac sample. `gfxinfo` confirmed `Skia (Vulkan)` and
`Skia (OpenGL)`.

| Pair | Renderer | Cold start, median (range) | Frames 50th / 90th / 99th | Mac, Metal | Load, free |
|---|---|---|---|---|---|
| 1 | skiagl | 96 ms (82 to 103) | 5 / 6 / 8 ms, 604 frames | 1,888 MB, 631 MB | 1.8 to 2.1, 58 to 63 % |
| 1 | skiavk | 83 ms (78 to 379) | 6 / 19 / 24 ms, 560 frames | 1,770 MB, 507 MB | 1.9 to 2.3, 62 to 65 % |
| 2 | skiagl | 91 ms (88 to 105) | 6 / 7 / 9 ms, 559 frames | 1,899 MB, 630 MB | 2.2 to 3.8, 59 to 62 % |
| 2 | skiavk | 80 ms (74 to 92) | 5 / 6 / 8 ms, 517 frames | 1,748 MB, 505 MB | 2.1 to 2.3, 61 % |
| 3 | skiavk | 80 ms (74 to 90) | 5 / 6 / 8 ms, 532 frames | 1,740 MB, 505 MB | 2.6 to 2.7, 57 % |
| 3 | skiagl | 93 ms (86 to 115) | 6 / 8 / 20 ms, 545 frames | 1,875 MB, 630 MB | 2.6 to 2.8, 61 % |

**skiavk is the default now** (`6485df8`): in every pair it held 125 MB less Metal and 120 to 150 MB less of the Mac,
and its cold start was 11 to 13 ms faster. Frame times are even: one bad scroll each (skiavk's first, 90th
percentile 19 ms, and skiagl's last, 99th 20 ms). skiavk's very first start took 379 ms, the first Vulkan start of
Settings in this instance; whether each new instance pays that once per app was not checked. After the change, a
fresh GPU VM's instance reads `debug.hwui.renderer` skiavk and Settings reports `Pipeline=Skia (Vulkan)`
(`runtime/gpu-skiavk/pipeline.txt`).

### Not measured or open

- The frozen GPU instance's Metal memory (162 MB on skiavk, 297 MB on skiagl) is the open item: freeing GPU memory before a freeze (trimming
  apps, SurfaceFlinger releasing its buffers) or not giving a frozen spare any GPU allocations. Not tried.
- Pixels in a Mac window, CPU while scrolling (needs a window host's debug socket), games: not rerun in the runtime.
- A software instance in a GPU VM, and a per-instance switch: not built.
- `tug android list` reported adb at 15565 in most boots and 15665 in the last one (stepped past a port another home
  held); adb itself was not used, only `tug android shell`.

## Round 4: the frozen GPU instance's Metal memory (2026-12-16)

Branch `feat/android-gpu`, dev tugd `TUG_HOME=~/.tug-android-gpu` from `build/tug-gpu` with `TUG_GPU=venus` and
`TUG_NO_WINDOW_HOSTS=1`, apps on Skia over Vulkan. The `~/.tug-android-rt` dev VM and the installed Tug ran beside it.
Raw output in `bench/results/android-gpu/freeze/`; every file carries the load average and memory_pressure's free percent.

### Who held it

Found on one VM by acting on the instances and reading tugd's Metal (`vmmap`, `IOAccelerator (graphics)` resident)
after each act (`freeze/explore/metal-steps.txt`, dumps beside it):
- **SurfaceFlinger holds nearly all of it, and it is not window buffers.** With zygote, system_server and the apps
  stopped, Metal fell from 177.6 to 17.1 MB (composer and allocator, 13 MB of it composer); SurfaceFlinger started
  again on its own, boot animation stopped, held 160.1 MB. Opening Settings added 12.6 MB and closing it gave it back;
  restarting the launcher changed nothing.
- **One 128.0 MB region, fully resident**, sits among tugd's Metal regions; the rest are 16 KB to 1 MB. It is
  KosmicKrisp's geometry heap (`kk_init_heap` in `kk_cmd_draw.c`): 128 MB per Vulkan device, made on the first draw
  KosmicKrisp has to unroll, kept until the device goes. One cause of an unroll is a fragment shader with flat
  varyings when the last vertex is the provoking one (`requires_unroll_flatshade`); Metal has only the first. ANGLE
  asks for GL's last vertex through `VK_EXT_provoking_vertex` (its `provokingVertex` feature), so SurfaceFlinger's
  RenderEngine pays the 128 MB. With `debug.angle.feature_overrides_disabled=provokingVertex` and the framework
  restarted, the region is gone and Metal reads 40.7 MB; disabling `supportsIndexTypeUint8` alone leaves it (168.1 MB).
- What a booted instance draws with, from the thawed spare's `dumpsys`: SurfaceFlinger's three 1080x2400
  `FramebufferSurface` buffers (30 MB), the launcher's window (BLAST) buffers and a 9.9 MB Skia scratch surface, and
  Settings' process from `FallbackHome` with a 48 KB GPU cache. In the VM: 15 dma-bufs of 10.4 MB for two instances.

### What each idea did

| Idea | Metal | Whole Mac cost of the frozen spare | Thaw to window | Kept |
|---|---|---|---|---|
| Display off before the freeze (`input keyevent KEYCODE_SLEEP` on the thawed spare) | +138.5 MB (338.6 to 477.1), not given back after 15 s | not measured | not measured | no |
| `am send-trim-memory` COMPLETE to the launcher and Settings | -6.0 MB (477.1 to 471.1) | not measured | not measured | no |
| ANGLE without `provokingVertex` (a prop for every GPU instance) | frozen spare 38.7 and 36.1 MB, from 175.2 | 114 and 115 MB, from 239 MB | see below | yes |

Display off runs the screen-off ColorFade: system_server opens three render-node clients and SurfaceFlinger two more,
and they keep a screenshot buffer and a GL context, most likely with a 128 MB heap of their own (+138.5 MB). Trimming
frees only HWUI caches, which hold almost nothing in an idle instance. Both were stopped at the Metal reading, taken on
the thawed spare of the exploration VM, so their whole Mac cost and thaw time were not measured.

### The fix (`guest/agent/android/props.go`)

`debug.angle.feature_overrides_disabled=provokingVertex` joins the GPU props, so ANGLE in SurfaceFlinger and in every
GLES app leaves Vulkan's first-vertex convention on. Nothing changed in freeze, thaw or `compress.go`. Cost of one
frozen instance by the phase 1b method (`rt-phase1d.sh cost`, a fresh VM each, 100 s idle and one compaction):

| | Before (`freeze/baseline`) | After, run 1 (`freeze/no-provoking`) | After, run 2 (`freeze/no-provoking-2`) |
|---|---|---|---|
| Empty VM, Mac | 735 MB (load 3.9, 61 % free) | 730 MB (load 3.4, 56 %) | 736 MB (load 5.8, 58 %) |
| One idle instance, Mac, Metal | 1,146 MB, 161.1 MB (load 3.9, 62 %) | 1,034 MB, 44.7 MB (load 4.0, 61 %) | 1,028 MB, 46.4 MB (load 4.9, 50 %) |
| With the frozen spare behind it, Metal | 1,385 MB, 336.3 MB (load 3.2, 62 %) | 1,148 MB, 83.4 MB (load 4.9, 59 %) | 1,143 MB, 82.5 MB (load 3.9, 56 %) |
| **So one frozen instance costs** | **239 MB, 175.2 MB of it Metal** | **114 MB, 38.7 MB Metal** | **115 MB, 36.1 MB Metal** |
| Frozen spare in the VM: cgroup, swapped to zram, zram's memory | 54, 156, 42 MB | 81, 181, 48 MB | 66, 189, 51 MB |

- **A frozen GPU instance now costs 114 to 115 MB, under the software instance's 128 MB of round 3** (another day; not
  rerun here) and 14 MB over the 100 MB aim. The idle instance gains as much: 292 to 304 MB over the empty VM against
  411 MB before.
- The Mac was busier in the two runs after the fix: macOS had compressed 98 to 489 MB of tugd's guest memory
  (`swapped` in each line), none in the run before. `hostMemoryBytes` moved by 5 to 6 MB between the two runs after.
- The 36 to 39 MB of Metal left are, by size, about SurfaceFlinger's three framebuffers (30 MB); not checked further,
  and freeing them before a freeze was not tried.

Timings, 5 runs each, median and range, before (`freeze/baseline-times`, the old root disk, prop absent) and after
(`freeze/no-provoking-2` and `-3`, prop read back as `provokingVertex`), each from a fresh VM:

| | Before | After |
|---|---|---|
| Thaw from zram (60 s frozen) to Settings' window | 0.21 s (0.21 to 0.22; load 2.9 to 4.4, 57 to 63 %) | 0.21 s (0.20 to 0.21; load 2.5 to 3.7, 62 to 63 %) |
| Spare hand-out to Settings' window | 0.31 s (0.29 to 0.34; load 2.1 to 3.5, 62 to 65 %) | 0.32 s (0.30 to 0.33; load 2.2 to 3.4, 62 to 64 %) |
| App open, `am start` of Settings to its window | 0.17 s (0.16 to 0.17; load 2.2 to 2.8, 61 to 64 %) | 0.16 s (0.16 to 0.17; load 2.4 to 2.7, 61 to 63 %) |

The fix costs no time. The first after-run of open and hand-out (`no-provoking-2`) gave 0.21 s (0.20 to 0.44) and
0.36 s (0.31 to 0.39) at load 3.5 to 6.1 and 45 to 50 % free; at the before-run's load (`no-provoking-3`) they match it.

### First Vulkan start in a handed-out instance

`freeze/no-provoking-2/first-start.txt`: a new name takes the spare, then six cold starts of Settings (`am force-stop`,
`am start -W`): 87, 87, 76, 94, 85, 104 ms TotalTime (load 2.5 to 2.7, 63 to 64 % free). The first is no slower, so
nothing was carried in the golden /data. Settings' process already runs in the spare (`FallbackHome` draws during
boot), which may be why; an app the spare never drew was not tried. Round 3's 379 ms was Settings' first start after
switching the running instance's renderer, with no cache for the new one.

### Not measured or open

- Pixels: no Mac window this round (`TUG_NO_WINDOW_HOSTS=1`); tugd reported Settings' window in every timed run.
  Without `provokingVertex`, ANGLE draws GL flat-shaded varyings from the first vertex instead of the last. Android's
  UI was not looked at; a GLES app or game that relies on the last vertex would draw wrong colours.
  No game was run. The other way out is in KosmicKrisp: a smaller heap (Asahi's Honeykrisp reads its size from
  drirc) or one that grows on demand; the heap aborts the GPU when it overflows, so a fixed smaller size needs care.
- skiagl against skiavk: round 3's 125 MB less Metal for skiavk is about this heap's size, so with the prop ANGLE apps
  may cost the same as Vulkan ones. Not measured.
- Display off and trim memory: Metal only, on a thawed spare; whole Mac cost and thaw time not measured.
- The 36 to 39 MB of Metal still held by a frozen instance and the 14 MB over the 100 MB aim.
- Games and several instances with the prop: not run.

## Round 5: flat shading without `provokingVertex` (2026-12-16)

Round 4's prop turned ANGLE's `provokingVertex` off for every process. This round checked what that does to pixels,
and found it breaks GLES flat shading, so the override now goes to SurfaceFlinger alone. Same setup as round 4 (dev
tugd `TUG_HOME=~/.tug-android-gpu` from `build/tug-gpu`, `TUG_GPU=venus`, `TUG_NO_WINDOW_HOSTS=1`; windows only
through Stage). Raw output in `bench/results/android-gpu/flat/`.

### The test (`spike/android/gpu/flat/`)

`flat.c` is a native arm64 binary (NDK 27, API 33): an EGL pbuffer of 64x64, a GLES 3.0 context, and a `flat`
varying that is red, green, blue and yellow on vertices 0 to 3. It draws four primitives, each in its own quarter:
a triangle, a triangle indexed 2 0 1 with byte indices, a strip of two triangles and a fan of two triangles. Then
`glReadPixels`, and each of the six samples is printed against the colour GLES requires (the last vertex of each
triangle), with the vertex it actually came from. It exits 1 when any sample is wrong. `run.sh` builds it, pushes it
with adb and runs it once with the instance's prop and once with the prop emptied by `setprop` (each run a new
process, since ANGLE reads the prop at start), then each primitive alone, counting tugd's 128 MB Metal regions while
the test holds its context. How to build and run is in `run.sh`'s header.

**Native GLES loads ANGLE** (`as-shipped.txt`): Android's EGL loader, `GL_RENDERER` `ANGLE (Apple, Vulkan 1.4.357
(Virtio-GPU Venus (Apple M4 Pro) ...))`, `OpenGL ES 3.1.0 (ANGLE 2.1.20440)`, and the process maps
`/vendor/lib64/egl/libEGL_angle.so`, `libGLESv2_angle.so` and `/vendor/lib64/hw/vulkan.virtio.so`.

### Pixels (`as-shipped.txt`, the round 4 root disk)

| Draw | GLES wants (last vertex) | Prop `provokingVertex` (round 4) | Prop empty |
|---|---|---|---|
| Triangle 0 1 2 | 0 0 255 255 (blue) | 255 0 0 255, red, first vertex | 0 0 255 255 |
| Triangle indexed 2 0 1 | 0 255 0 255 (green) | 0 0 255 255, blue, first index | 0 255 0 255 |
| Strip, triangle 0 | 0 0 255 255 (blue) | 255 0 0 255, red | 0 0 255 255 |
| Strip, triangle 1 | 255 255 0 255 (yellow) | 0 255 0 255, green | 255 255 0 255 |
| Fan, triangle 0 | 0 0 255 255 (blue) | 0 255 0 255, green | 0 0 255 255 |
| Fan, triangle 1 | 255 255 0 255 (yellow) | 0 0 255 255, blue | 255 255 0 255 |
| | | **6 of 6 wrong** | **6 of 6 right** |

- **Without `provokingVertex`, every flat-shaded GLES draw takes its first vertex.** ANGLE has no other way to get
  GL's rule here, so round 4's prop broke flat shading for every GLES app and game.
- The override really took effect: the same binary flips between the two columns with only the prop changed, and a
  plain triangle draw made the 128 MB heap only with the prop empty (0 regions with it, 1 without).
- Byte indices and fans made the heap with the prop as well (1 region each): Metal has neither, so KosmicKrisp unrolls
  them whatever the provoking vertex. A GLES app that draws them pays the 128 MB while it runs, prop or not.
- `GL_ANGLE_provoking_vertex` was absent from the extension string both ways, so it does not show the feature's state.

### Option (a) is not possible on Android 13 (`renderengine-skiavk.txt`)

The brief's first option was to restore `provokingVertex` everywhere and move SurfaceFlinger's RenderEngine to Skia
on Vulkan. With `debug.renderengine.backend=skiavk` and the framework restarted, RenderEngine came up on ANGLE GLES
again. Android 13's `surfaceflinger` has no Vulkan RenderEngine (`SkiaGLRenderEngine` and `REThreaded` only, no
`skiavk` string); that backend came with Android 14.

### What went in: SurfaceFlinger alone without `provokingVertex`

ANGLE on Android also takes the override from the environment variable `ANGLE_FEATURE_OVERRIDES_DISABLED`
(`env-override.txt`: with the prop empty, the test with the variable drew first-vertex colours and without it the
right ones), and init can set a variable for one service. So:
- `guest/agent/android/props.go` drops `debug.angle.feature_overrides_disabled` from the GPU props: apps get GL's
  last vertex again.
- `guest/android/gpu/system/etc/init/surfaceflinger.rc` is the image's rc with
  `setenv ANGLE_FEATURE_OVERRIDES_DISABLED provokingVertex` added, laid over `/system` by the GPU layer.

That is two lines of config and no driver change, so option (b) (a KosmicKrisp heap that grows on demand) was not
started. The rc is a copy: a new image whose `surfaceflinger.rc` changes needs the copy redone.

Checked on the rebuilt root disk: the prop reads empty and SurfaceFlinger's `/proc/<pid>/environ` holds the variable
(`sf-env-1/override.txt`); the test draws 6 of 6 right, and so does each primitive alone (`sf-only.txt`); tugd has no
128 MB region with an idle instance and the frozen spare, one while the test runs, none after it exits
(`sf-only.txt`, `sf-env-2/heaps.txt`); Settings' window shows through Stage (`settings-new-build.png`).

### System UI pixels

On Tug, SurfaceFlinger composes app windows on the device: `dumpsys SurfaceFlinger` shows
`usesDeviceComposition=true` and the app layer as `DEVICE`, so the Mac window holds Settings' own buffer (HWUI on
Skia over Vulkan) and RenderEngine does not draw it. Stage screenshots of Settings with SurfaceFlinger with and
without `provokingVertex` decode to the same pixels, 0 of 2,592,000 bytes different (`settings-sf-provoking-on.png`,
`settings-sf-provoking-off.png`). Forcing client composition (`service call SurfaceFlinger 1008 i32 1`) took the
window off tugd's list, so RenderEngine's own output could not be looked at.

### Mac cost and times

Cost of one frozen instance by round 4's method (`rt-phase1d.sh cost`, a fresh VM each, 100 s idle and a compaction):

| | Round 4, run 1 | Round 4, run 2 | Round 5, run 1 (`sf-env-1`) | Round 5, run 2 (`sf-env-2`) |
|---|---|---|---|---|
| Empty VM, Mac | 730 MB | 736 MB | 734 MB (load 3.6, 63 % free) | 735 MB (load 4.5, 63 %) |
| One idle instance, Mac, Metal | 1,034 MB, 44.7 MB | 1,028 MB, 46.4 MB | 1,003 MB, 33.7 MB (load 2.7, 65 %) | 1,022 MB, 38.6 MB (load 2.6, 61 %) |
| With the frozen spare, Mac, Metal | 1,148 MB, 83.4 MB | 1,143 MB, 82.5 MB | 1,149 MB, 77.0 MB (load 2.6, 64 %) | 1,135 MB, 72.7 MB (load 2.2, 61 %) |
| **One frozen instance costs** | **114 MB, 38.7 MB Metal** | **115 MB, 36.1 MB Metal** | **146 MB, 43.3 MB Metal** | **113 MB, 34.1 MB Metal** |
| Frozen spare in the VM: cgroup, zram swap, zram memory | 81, 181, 48 MB | 66, 189, 51 MB | 52, 206, 57 MB | 52, 211, 58 MB |

- **The memory saving holds.** The frozen instance's Metal stays at 34 to 43 MB, nowhere near the 128 MB heap, and
  the totals with the frozen spare (1,149 and 1,135 MB) sit where round 4's did (1,148 and 1,143).
- Run 1's 146 MB comes from its idle-alone sample, 19 to 31 MB lower than the other three (1,003 MB); its sample with
  the spare matches. Not explained; run 2 gives 113 MB.

Timings from `sf-env-1`, 5 runs each, median and range, same fresh VM as its cost run:

| | Round 4, after | Round 5 |
|---|---|---|
| Thaw from zram (60 s frozen) to Settings' window | 0.21 s (0.20 to 0.21; load 2.5 to 3.7, 62 to 63 %) | 0.22 s (0.21 to 0.23; load 2.2 to 3.2, 59 to 62 %) |
| Spare hand-out to Settings' window | 0.32 s (0.30 to 0.33; load 2.2 to 3.4, 62 to 64 %) | 0.32 s (0.29 to 0.36; load 2.7 to 3.4, 59 to 64 %) |
| App open, `am start` of Settings to its window | 0.16 s (0.16 to 0.17; load 2.4 to 2.7, 61 to 63 %) | 0.16 s (0.16 to 0.17; load 2.3 to 2.6, 64 to 65 %) |

All three are within 10 % of round 4 (thaw +5 %).

### Not checked or open

- A real GLES app or game: only the test. Apps on HWUI are on Skia over Vulkan and do not use ANGLE.
- RenderEngine's own pixels with the first vertex: where it draws (client composition, screenshots, the screen-off
  ColorFade) was not looked at. It has run this way since round 4.
- A GLES app that draws flat-shaded, fans or byte indices holds a 128 MB heap while it runs, and keeps it if frozen
  alive. Option (b), a heap that grows on demand, would remove that; not tried.
- Which wins when the prop and the variable disagree; the build sets no prop.
- The boot animation runs with `provokingVertex` on now. No 128 MB region was left after boot; whether it made one
  while it ran was not measured.
- Once, after a hand `stop`/`start` of the framework with SurfaceFlinger back on `provokingVertex`, tugd's Metal read
  967 MB. Not looked into; the measured runs use fresh VMs.
- The heap check after run 2 waited for a new frozen spare that the agent does not make after the cost step kills the
  spare; it was stopped and read the idle instance alone instead (0 regions, Metal 38.6 MB).
