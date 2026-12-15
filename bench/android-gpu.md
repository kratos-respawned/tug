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
