# Android on the Mac's GPU: spike

Branch `feat/android-gpu`, 2026-12-15. Plan: `research/android.md` phase 5. Dev tugd from this worktree, `TUG_HOME=~/.tug-android-gpu` (4 CPUs, 4096 MiB, subnet 192.168.236.0, `appSound` false, `TUG_NO_WINDOW_HOSTS=1`), adb on 15585. M4 Pro, macOS 27, on mains power. Raw output in `bench/results/android-gpu/`.

**Result: Android does not draw on the Mac's GPU yet.** Venus works inside Android: a Vulkan program in Android sees `Virtio-GPU Venus (Apple M4 Pro)` on KosmicKrisp. But nothing in Android can allocate a GPU buffer, so SurfaceFlinger cannot start and Android does not finish booting with the GPU switched on. The cause is Mesa's GBM on the guest side: it never starts Zink, neither the vendor image's Mesa 26.0.8 nor Mesa main built for Android here. No window, scroll, game or GPU memory number exists for the GPU path; only the software baseline and the cost of the idle GPU device were measured.

## What was built

| Part | How | Output |
|---|---|---|
| KosmicKrisp | `spike/gpu/build-kosmickrisp.sh` (now takes `SPIKE` and `OUT` like the other scripts) | `libvulkan_kosmickrisp.dylib` 8.9 MB |
| virglrenderer | `build-virglrenderer-fork.sh` (steamac's fork, 24 patches) | 1.8 MB |
| libkrun | `build-libkrun.sh` against the fork: Tug's 25 patches plus the steamac GPU set | linked into tugd in place of the stock one |
| Guest kernel | `guest/kernel/build.sh gpu`: `tug.fragment` plus `gpu.fragment`, so binder, binderfs, sw_sync, dma-buf heaps, `ANON_VMA_NAME` and virtio-gpu are all in (checked in `config-arm64-gpu`) | `Image-gpu` |
| tugd | `TUG_GPU=venus` calls `krun_set_gpu_options2(VENUS \| NO_VIRGL, 8 GiB)`; the driver comes from `VKR_VULKAN_DRIVER` | before this, the product tugd had no GPU call at all: the GPU path was reachable only from the spike's launcher and window app |
| Compositor | `zwp_linux_dmabuf_v1` for LINEAR ARGB, XRGB, ABGR and XBGR; each dmabuf is mapped once when it arrives and read like shm; R G B A layers are swapped while painting | `cargo test` passes (11 and 20 tests, one new) |
| Mesa for Android | `spike/android/gpu/build-mesa.sh`: Mesa main (the KosmicKrisp tree) with the NDK, Zink and Venus only, laid over `/vendor/lib64` with `GPU=1` | 16 MB stripped, against 33 MB for the vendor's `libgallium_dri.so` alone |

Host sources were cloned into `/private/tmp/claude-501/s/454202727039/scratchpad/gpu/spike/`.

## What the vendor image ships

`/vendor/lib64/egl`: `libEGL_mesa`, `libGLESv2_mesa`, `libGLESv1_CM_mesa` and the same three for ANGLE. `/vendor/lib64/hw`: `vulkan.virtio.so` (Venus), `vulkan.lvp.so`, `vulkan.{broadcom,freedreno,panfrost,radeon,pastel}.so`, `gralloc.default.so`, `gralloc.gbm.so`, `gralloc.minigbm_gbm_mesa.so` with its 4.0 allocator service, `hwcomposer.waydroid.so`. Mesa is 26.0.8 (`libgallium_dri.so` with Zink, llvmpipe and others, `dri_gbm.so`, `libgbm_mesa.so`). No `/vendor/lib64/dri`.

Waydroid's `lxc.py` sets `ro.hardware.gralloc=gbm`, `ro.hardware.egl=mesa` and `gralloc.gbm.device` once it finds a render node, and no `ro.hardware.vulkan` for `virtio_gpu` (not in its driver map). The vendor's own props win for gralloc: Android reported `minigbm_gbm_mesa`. `spike/android/gpu/props` adds `ro.hardware.vulkan=virtio`. Waydroid's hwcomposer sends `gbm` and `cros` (minigbm) buffers as `zwp_linux_dmabuf_v1` with `create_immed`, after waiting on each layer's acquire fence (`gralloc_handler.cpp`, `hwcomposer.cpp`, read).

## How far it got, step by step (all from runs)

1. **`/dev/dri/renderD128` in Android: yes.** Waydroid binds it, mode 777.
2. **Mesa's own driver for virtio-gpu is virgl**, which the host refuses (`NO_VIRGL`): every virgl context create is answered with `VIRTIO_GPU_RESP_ERR_UNSPEC` (guest dmesg `response 0x1200 (command 0x200)`), and SurfaceFlinger aborts with `output buffer not gpu writeable`. `spike/android/gpu/overlay/vendor/etc/init/tug-gpu.rc` exports `MESA_LOADER_DRIVER_OVERRIDE=zink` from `early-init`; every service then has it (checked in `/proc/<pid>/environ`).
3. **Zink then failed with `vkCreateInstance failed (VK_ERROR_OUT_OF_HOST_MEMORY)`.** A small probe (`gpu/vkprobe.c`) and strace showed Venus's `DRM_IOCTL_VIRTGPU_RESOURCE_CREATE_BLOB` failing with `EINVAL`: the spike's kernel patch `virtio-gpu-blob-alignment-2-honor` refuses blob sizes not aligned to the host's 16 KiB pages, and Mesa 26.0 does not read the alignment parameter (Fedora's Mesa 26.2.8 does, which is why the Linux spike never met this). New Tug patch `virtio-gpu-blob-alignment-5-round-up.patch` rounds the size up instead. After it: **`vkprobe` in Android prints `device Virtio-GPU Venus (Apple M4 Pro), api 1.4`.**
4. **GBM still cannot allocate.** The minigbm allocator logs `GBM-MESA-WRAPPER: Unable to create BO, size=1080x2400` for every buffer, and SurfaceFlinger, on llvmpipe, aborts. `gpu/gbmprobe.c` reproduces it outside the allocator: Mesa's GBM loads `dri_gbm.so` and `libgallium_dri.so`, never opens `libvulkan.so` (strace), and falls back to KMS dumb buffers, which a render node refuses (`EACCES`). The override and the Android property `mesa.loader.driver.override` both make no difference.
5. **Mesa main built for Android does not fix it.** With `build-mesa.sh` laid over the vendor's Mesa, all libraries load (`gpu/dlprobe`), Venus still works (api 1.3, Mesa main's Venus), but `gbm_create_device` now returns NULL, again without opening `libvulkan.so`, and EGL logs `DRI2: failed to create screen` and `Failed to open any DRM device`. From reading `gbm_dri.c`, `kopper.c` and `pipe_loader_drm.c`, GBM asks for a kopper screen for Zink and the DRM pipe loader should then create Zink on the fd; where it stops was not found before the turn budget ran out.

So the GLES path is **Zink on Venus**, chosen because ANGLE on Venus would still need a gralloc that hands out dma-bufs Venus can import, and every gralloc in the image allocates through Mesa's GBM. Neither is working yet. The gralloc in play is `minigbm_gbm_mesa`.

## Windows

Not reached: no GPU buffer ever arrived at the compositor. The compositor's dmabuf path is built and unit-tested for its pixel order only; it has not seen an Android buffer. No Stage session was opened.

## Numbers

Same build (GPU kernel, GPU libkrun, new rootfs and compositor), Android in software rendering because the GPU run does not boot. Android chose `gralloc=default`, `egl=angle` without the GPU. Mac memory is tugd's `phys_footprint` (`footprint`), equal to `hostMemoryBytes` within 1 MB each time. Raw: `bench/results/android-gpu/<label>/`.

| Point | Mac (tugd) | Guest AnonPages / Cached | Android Used RAM | Load (1 min) | Free memory |
|---|---|---|---|---|---|
| VM idle, fresh, no GPU device (`vm-fresh-gpu-off`) | 384.6 MB | | | 2.25 | 60 % |
| VM idle, fresh, Venus configured (`vm-fresh-gpu-on`) | 385.9 MB | | | 1.90 | 60 % |
| VM idle after the GPU Android attempts (`vm-idle-gpu-on`) | 592 MB (peak 1.8 GB) | | | 3.30 | 59 % |
| Software Android idle, 90 s after boot (`sw-idle`) | 1,009 MB | 425 / 276 MB | 502 MB | 2.16 | |
| Settings open, 60 s (`sw-one-app`) | 1,048 MB | 422 / 312 MB | 546 MB | 2.81 | |
| Settings, Files and F-Droid open, 60 s (`sw-three-apps`) | 1,224 MB | 491 / 351 MB | 665 MB | 2.53 | |

- **An idle Venus device costs the Mac 1.3 MB and 8 GiB of address space**, as the Linux spike found (14 MB there with the window app). IOAccelerator 0.5 MB, one empty IOSurface.
- After the failed GPU boots the idle VM held 592 MB against 386 MB fresh: guest memory touched by Android and not yet given back, not GPU memory (IOAccelerator still 0.5 MB, `Untagged` 541 MB).
- Three apps in software cost 215 MB of the Mac over idle Android. With three apps, SurfaceFlinger is 128 MB PSS, DocumentsUI 230 MB and Settings 119 MB, most of it native heap drawn on the CPU.
- Boot in software on this build: 12.2 s from session start, 20.4 s from `docker run` (load 2.2), as in phase 1a.
- Cold start: `am start -W` printed `Status: ok` without `TotalTime` three times (`sw-cold-start.txt`), most likely because no Mac window was open; not measured.

Not measured, because the GPU path does not boot: scroll fps and frame times on the GPU, CPU of the app, SurfaceFlinger and the compositor on the GPU, GPU cold start, the game (SuperTuxKart 1.4 and Luanti 5.18.1 APKs are downloaded in the scratchpad's `gpu/fdroid/`, not installed), and the GPU path's memory parts. The software scroll was not rerun either (phase 1a: 50.5 fps, compositor 17.4 %); it needs the window host through Stage, left out for turns.

## Memory the GPU path would add, from reading and the Linux spike

Per window, against software rendering: the app's buffers (three 1080x2400 RGBA, 10.4 MB each) move from guest RAM to Metal buffers on the Mac (KosmicKrisp heaps, `IOAccelerator`), and the app's native heap shrinks because the GPU keeps textures, not the CPU. Mapping a Venus blob into the guest (`hv_vm_map`) adds no second charge (Linux G3). What the smallest path keeps: the compositor's canvas in the `frames` share (10.4 MB per window) and the window host's textures, as today. Fixed costs: Metal caches of virglrenderer and KosmicKrisp, 98 to 190 MB in G3, plus Zink and Venus in every GL process inside Android (driver code is shared; each process keeps its own command ring, a few MB). So a GPU Android pays about 100 to 200 MB of fixed Metal cost before the first window and should save CPU-side buffers per window. That is an estimate, not a measurement.

## Zero-copy display: what it would take

Today's path (built, not yet fed): the guest compositor maps the Android buffer (host memory seen through the guest), copies it into the window's canvas in the DAX `frames` share, and the window host uploads that into a Metal texture. Zero copy needs:
1. Scanout buffers allocated as IOSurface-backed `MTLBuffer` or `MTLTexture` by KosmicKrisp, which the steamac KosmicKrisp patches start (LINEAR images).
2. The guest compositor sends a virtio-gpu resource id instead of pixels: dmabuf fd to GEM handle (`DRM_IOCTL_PRIME_FD_TO_HANDLE`) to `VIRTGPU_RESOURCE_INFO`, in a new wire message.
3. tugd, which holds libkrun and virglrenderer, resolves the resource to its IOSurface and passes it to the window host (an `IOSurface` mach port over XPC or the existing GUI socket).
4. The window host sets the IOSurface as the layer's contents; the buffer goes back to Android only after the host has shown the next frame, so the release has to travel back through the compositor.

## Commits

- `621e35b` Take LINEAR dmabuf buffers in the compositor and read them like shm.
- `424b513` Give a dev tugd Venus with `TUG_GPU=venus`; KosmicKrisp script takes its folders.
- `5b65539` Round virtio-gpu blob sizes up to the host's alignment.
- `e7c7709` Boot Android with `GPU=1`: Venus props, Zink override, Mesa for Android, probes.
- This file and the raw results.

## What it needs next

1. Find where Mesa main's GBM stops for Zink on Android (`gbmprobe` with a debug Mesa build; the first suspect is `pipe_loader_drm_probe_fd` or the kopper loader extension). Once GBM allocates, SurfaceFlinger can use Zink and the rest of this plan runs.
2. If GBM on Zink stays out of reach: a minigbm with its own `virtgpu` backend that allocates Venus blobs directly (ChromeOS's arcvm setup), with ANGLE on Venus for GLES.
3. Then the measurements above, through Stage.
