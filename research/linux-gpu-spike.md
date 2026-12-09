# GPU spike, steps 1 and 2: Vulkan from a Tug guest on the Mac's GPU

Run on 2026-12-08 on the M4 Pro (24 GB, 12 cores), macOS 27, following `research/linux-gpu.md` section 5. Folder `S=/Users/kratos/hehe/tug-gpu-spike`, outputs in `$S/out`, the VM folder in `$S/vm`. Step 3 was run on 2026-12-09: first on upstream virglrenderer (stopped in milestone A), then on steamac's virglrenderer fork (milestones A to D); see "Step 3" at the end.

**Result: step 1 passes, step 2 passes on both host drivers with one pass mark missed at vkmark's default size.** A container in Tug's VM, on Tug's own kernel and root file system, sees `Virtio-GPU Venus (Apple M4 Pro)` with Vulkan 1.4 and runs every vkmark scene with no VMM abort, on KosmicKrisp and on MoltenVK. Route A is alive.

## What was built

| Part | Source and commit | Patches | Output and size |
|---|---|---|---|
| virglrenderer | upstream main `7b0f9d6ad3a8aca067f086fd9999a37a167d3a6e` | none | `libvirglrenderer.1.dylib`, 3.07 MB, build 5 s |
| KosmicKrisp | Mesa `f8069bb2f043fa6064cd50b2ab6ce8873cde6a7b` | none | `libvulkan_kosmickrisp.dylib`, 8.93 MB (8.37 MB stripped), both meson builds 41 s |
| Vulkan loader | Homebrew `vulkan-loader` 1.4.363 (already installed) | none | `libvulkan.1.dylib`, 0.68 MB |
| MoltenVK | Homebrew 1.4.2 | none | `libMoltenVK.dylib`, 5.34 MB |
| libkrun | `c4d283c233bc0ae1993c289ec2a1b4da2242f1f8` (v1.19.8), features `blk,net,gpu` | Tug's 25, then steamac (`671c66b`) 0001 to 0005 and an adapted 0020 | `libkrun.dylib`, 5.26 MB, build 17 s |
| Guest kernel | 6.18.66, `guest/kernel/build.sh gpu` | Tug's 11, plus mainline `7b5121c3374e`, `47248e0d8264` (context adapted), `6bd7e82e2653`, steamac kernel 0001 | `build/guest/Image-gpu`, 29.0 MB, about 5 min |
| Guest root | `tug-integration/build/guest/rootfs.img` of 2026-12-08 (cloned, never written) | `/etc/inittab` and `/etc/tug/spike` replaced in the copy | |
| Container | `fedora:44` with `mesa-vulkan-drivers vulkan-tools vkmark mesa-dri-drivers glmark2`, built on Tug's engine | | Mesa 26.2.8, saved as a 180 MB tar |

Installed with Homebrew: `dtc` and `lld`, nothing else.

Scripts, all rerunnable, in `spike/gpu/`: `build-kosmickrisp.sh`, `build-virglrenderer.sh` (with the Venus check on both drivers), `build-libkrun.sh` with `steamac-patches.txt`, `launcher.c`, `run.sh <bench|venus|idle> <kosmickrisp|moltenvk> [--no-gpu]`, `guest-spike.sh`, `idle.sh`. Kernel parts are in `guest/kernel/` (`gpu.fragment`, `patches/virtio-gpu-blob-alignment-*.patch`).

## Step 1: host Vulkan stack, no VM

| Check | KosmicKrisp | MoltenVK |
|---|---|---|
| Device reported by the driver | `Apple M4 Pro`, Vulkan 1.4.368 | `Apple M4 Pro`, Vulkan 1.4.357 |
| `venus_check`: renderer init, Venus capset (160 bytes, vk.xml 1.4.357), context, mappable blob exported as SHM fd, map info | OK | OK |

Pass. virglrenderer's own tests could not run (see deviations), so `venus_check` stands in for them.

## Step 2: Vulkan in the guest, headless

Launcher: 4 vCPUs, 4 GiB, Venus with no virgl and an 8 GiB window, no display. Guest dmesg: `features: +context_init +blob_alignment`, `/dev/dri/renderD128` present, no blob map refused.

`cargo test -p krun-devices --features gpu --lib -- virtio::gpu`: 5 passed.

`vulkaninfo --summary` in the Fedora 44 container, on both host drivers:
```
apiVersion = 1.4.343   deviceName = Virtio-GPU Venus (Apple M4 Pro)   driverName = venus   driverInfo = Mesa 26.2.8
```

vkmark `--winsys headless`, all scenes finished, exit 0 every run:

| Driver | Default size (800x600) | 2880x1800 |
|---|---|---|
| Venus on KosmicKrisp | 3924 (first run 3819) | 2333 |
| Venus on MoltenVK | 3873 | 2051 |
| lavapipe (4 vCPUs) | 1410 (first run 1414) | 246 |
| **Venus on KosmicKrisp / lavapipe** | **2.8x** | **9.5x** |

Venus sits at 3500 to 4100 fps in every scene at the default size, a floor of about 0.25 ms per frame whatever the scene draws, so that size measures the round trip through virtio-gpu, not the GPU. lavapipe beats it on `cube` and `clear` (4331 and 5631). At Retina size the GPU work dominates and the ratio passes. KosmicKrisp is 14 percent ahead of MoltenVK at 2880x1800 and level at the default size; MoltenVK is flat across scenes even at 2880x1800 (1252 to 2178).

Idle launcher, 60 s sampled after 30 s of rest, guest booted to a shell (`idle.sh`):

| | Physical footprint | RSS | CPU of one core |
|---|---|---|---|
| GPU configured, unused | 223 MB | 229 MB | 0.11 percent |
| No GPU | 209 MB | 214 MB | 0.10 percent |
| Difference | 14 MB | 15 MB | 0.01 percent |

Pass marks:
- `vulkaninfo` names `Virtio-GPU Venus (Apple M4 Pro)` with API 1.4: pass.
- vkmark finishes all scenes with no VMM abort: pass, on both drivers.
- vkmark at least 5 times lavapipe: **missed at the default size (2.8x)**, met at 2880x1800 (9.5x). The plan did not name a size; step 5 uses Retina sizes.
- Idle cost within 50 MB and 0.2 percent: pass (14 MB, 0.01 percent).

Host driver: KosmicKrisp works, unpatched, from Mesa main. The MoltenVK fallback was not needed and was run once for comparison.

## Deviations from the plan, and why

1. **virglrenderer built with `-Dtests=false`.** Upstream's meson asserts "Tests require EGL", and macOS has no EGL. steamac also builds without tests. `venus_check` is the test.
2. **virglrenderer cloned from the upstream clone in `tug-gpu-research`** at the same commit instead of from GitLab, to save a download. The script clones from GitLab.
3. **`venus_check` without its first case.** That case tests a steamac virglrenderer patch (refusing GL without context callbacks); on upstream it calls a NULL callback and crashes. The rest of the file is unchanged.
4. **The driver is reached through the Vulkan loader, not a `libvulkan.dylib` symlink to the KosmicKrisp dylib.** Upstream virglrenderer looks up `vkGetInstanceProcAddr`; the KosmicKrisp dylib exports only `vk_icdGetInstanceProcAddr`, so the plan's symlink fails at context creation (`dlsym ... vkGetInstanceProcAddr: symbol not found`). The symlink points at Homebrew's loader, and `VK_DRIVER_FILES` names an ICD file for KosmicKrisp or MoltenVK. For the bundle: either ship the loader (0.68 MB) or take steamac's virglrenderer patch 0013 (driver by path), as 4.3 item 3 already foresaw.
5. **steamac 0020 adapted.** It does not apply without 0007, which changes `Gpu::new`. The adapted copy only changes the test: the display module path and the `render_server_fd` argument. It is `spike/gpu/0020-...-without-0007.patch`, with the author kept.
6. **Tug carries 25 libkrun patches now, not 21.** All 25 plus the GPU subset applied and compiled.
7. **Mainline `47248e0d8264` needed a context fix.** 6.18 has no `blob_hints` line in `verify_blob`; the hunk is otherwise the same. The other three applied with offsets.
8. **The GPU kernel was built in a copy of the cached tree** (`linux-6.18.66-gpu` in the `tugbuild-cache` volume, copied with its objects), so `build.sh`'s patch switching never touched the tree the main checkout uses. Built with `BUILD_CONTEXT=tug`.
9. **`build.sh gpu` prints "fragment not applied: CONFIG_DRM=n" and "CONFIG_SOUND=n".** Those lines come from `tug.fragment`, which the GPU fragment overrides on purpose. The resulting config has everything the GPU fragment asks for. If the variant stays, the check in `build.sh` should compare against the last fragment that sets a key.
10. **No network in the guest and no `dnf` in the guest.** The launcher has no net device, so the Fedora image was built on Tug's engine and loaded from a tar in the share. Same packages as the plan's command.
11. **Tug's root has `dockerd` but no `docker` command.** A static `docker` from the `docker:cli` image is in the share. Containers run with `--runtime runc`, because Tug's default `tug-runc` expects the agent. The copy's `inittab` runs the spike script once instead of `tug-agent`.
12. **The launcher is C, 57 lines**, from `smoke.c`'s calls plus Tug's kernel, disks and share. No vsock, no console port.
13. **Extra vkmark runs at 2880x1800**, to read the 5x mark against a size where the GPU, not the round trip, is measured.

## Failures met and how they were resolved

| Failure | Cause | Fix |
|---|---|---|
| meson: "Tests require EGL" | macOS has no EGL | `-Dtests=false` (deviation 1) |
| `venus_check` segfault | its first case needs a steamac patch | dropped that case (deviation 3) |
| `venus_check` blob create fails on KosmicKrisp, `server: failed to dispatch context op 1` | ICD exports no `vkGetInstanceProcAddr` | loader plus ICD file (deviation 4) |
| steamac 0020 does not apply | depends on 0007 | adapted test hunk (deviation 5) |
| libkrun link: `library 'virglrenderer' not found` | rutabaga's build passes no `-L` | `LIBRARY_PATH=$O/lib` |
| Kernel patch 2 rejected | 6.18 context | adjusted hunk (deviation 7) |
| Guest: `docker: not found` | rootfs has no CLI | static CLI in the share (deviation 11) |

No hang on the first client (fences work with 0004), no refused blob map, no VMM abort in any run. The only libkrun warnings were `proxy server with pid -1` at start and `server: socket disconnected` when each Vulkan client exited.

## Section 7.2 items now settled

| Assumption | Now |
|---|---|
| Upstream virglrenderer main works with steamac's 0002 without the UTM fork | **Settled, yes,** for headless Venus: context, blobs, fences, vkmark at Retina size. Scanout is step 3. One gap: upstream needs a Vulkan loader or a driver-by-path patch (deviation 4). |
| Fedora's and Ubuntu's aarch64 Mesa include Venus and Zink | **Fedora 44 settled, yes:** `virtio_icd.aarch64.json` and `zink_dri.so` in Mesa 26.2.8. Ubuntu not checked. |
| The taken patches compile together with Tug's stack | **Settled for the GPU subset** (0001 to 0005, 0020 adapted) on Tug's 25: compiles, 5 GPU unit tests pass. The sound, display and pause patches were not compiled. Pause safety with fs on the vCPU thread is still open (G6). |
| KosmicKrisp dylib size, virglrenderer dylib size, build times | **Settled:** 8.93 MB (8.37 MB stripped) and 3.07 MB, plus 0.68 MB for the loader. KosmicKrisp both stages 41 s, virglrenderer 5 s, libkrun 17 s, kernel about 5 min. The plan's 15 to 30 MB estimate for KosmicKrisp was high. |

Still open: LINEAR images for scanout on upstream KosmicKrisp (step 3), everything about desktops, EFI and stock kernels (step 4), frame rates at Retina size on a desktop (step 5), sound.

## What step 3 needs

Nothing blocks it. It needs patches 0007, 0015, 0016, 0022 and feature `input` on top of this build, a display back end in the launcher, and `DRM_VIRTIO_GPU_KMS` already on in `gpu.fragment`. Decide first whether the bundle carries the Vulkan loader or steamac's virglrenderer 0013, since everything after this builds on that choice.

## Step 3: a guest picture in a Mac window

Plan: `research/linux-gpu-step3-plan.md`. Two passes. The first, on upstream virglrenderer, is below; it stopped in milestone A. The second, on steamac's virglrenderer fork, passed A and B and part of C; see "Step 3 on steamac's virglrenderer" after it.

**First pass, upstream virglrenderer. Result: the picture path works, Zink does not.** A Linux guest's `kmscube` shows in a Mac window at 2880x1800 (`research/gpu-spike/cube-llvmpipe.png`), but it is drawn by llvmpipe: Zink on Venus is refused on both host drivers, so the plan's stop condition was met and milestones B to D were not started.

What was built: libkrun with steamac 0007, 0015, 0016, 0022 and the original 0020 (all apply on Tug's 25 with no changes; the adapted 0020 is gone), features `blk,net,gpu,input`, 22 GPU unit tests pass. `spike/gpu/window/` (Swift, AppKit, about 450 lines: display back end with three CPU frames, Metal upload and draw, keyboard and absolute pointer devices, resize calls), `run-window.sh` and the shared `prepare-vm.sh`, guest modes `cube`, `soft`, `input`, `weston`, image `fedora-kms`.

| Pass mark | Result |
|---|---|
| Cube shows in the window | **Pass, on llvmpipe.** Screenshot taken with `screencapture -l` and looked at. |
| `kmscube` at least 60 fps | 167 fps at 2880x1800, on llvmpipe; the window shows 116 frames a second on average |
| Log names `zink` and `Venus` | **Fail** on KosmicKrisp, on KosmicKrisp with steamac's KosmicKrisp 0016 to 0021, and on MoltenVK |
| Copy plus upload of a 2880x1800 frame under 4 ms | **Pass, 2.04 ms** average over 82 s (`MTLTexture.replace` from the CPU frame) |

The app uses 4.3 cores while the cube spins (the 4 vCPUs running llvmpipe) and 2.45 GB physical footprint after 2 minutes; the 10-minute and idle measurements belong to milestone D and were not taken.

### Why Zink is refused

`eglinfo -B` with `MESA_LOADER_DRIVER_OVERRIDE=zink` falls back to llvmpipe on both the GBM and the surfaceless platform ("DRI2: failed to create screen"). Zink gets as far as its base-requirements warning (`have_EXT_custom_border_color` missing) and then gives up silently in Mesa's release build. `vulkaninfo` limited to Venus shows the cause: Venus offers `VK_EXT_physical_device_drm` but none of `VK_KHR_external_memory_fd`, `VK_EXT_external_memory_dma_buf` or `VK_EXT_image_drm_format_modifier`. Zink's DRM screen requires `KHR_external_memory_fd`. The guest gets those extensions only if the host renderer can export memory as fds and emulate the LINEAR modifier. Upstream virglrenderer cannot do that on macOS (it only fakes `KHR_external_memory_fd` in the host list so the guest accepts the device). steamac's virglrenderer fork has the emulation; its patch 0001, which the plan names as a fallback, edits that emulation and so cannot apply to upstream at all. MoltenVK gives the same extension list.

So route A needs, for desktops, either steamac's virglrenderer (the fork plus its patches, the step 1 fallback) or a port of its dma-buf and DRM-modifier emulation to upstream. That is a decision for the plan, not something the spike improvised.

### Failures met and how they were resolved

| Failure | Cause | Fix |
|---|---|---|
| `libdrm-utils` not found | Fedora calls it `drm-utils`; `weston-simple-egl` is in `weston-demo` | Dockerfile names `drm-utils` and the `weston-simple-egl` path; `egl-utils` added for `eglinfo -B` |
| Metal shader does not compile | `quad` is a reserved name in Metal | renamed |
| `kmscube` quits at once ("user interrupted!") | it quits when stdin is readable, and `docker run` gives it an empty stdin | stdin from a pipe that never writes |
| A rebuilt image was not used | the guest loaded the tar only when the tag was missing on the kept data disk | always `docker load` |
| Window full of noise or black, 120 frames a second | upstream virglrenderer with `NO_VIRGL` accepts 2D resources as no-ops, and steamac 0001 falls back to Rutabaga2D only when the create fails, so dumb framebuffers had no pixels and libkrun copied nothing into the frame | `spike/gpu/0101-rutabaga_gfx-create-2D-resources-in-Rutabaga2D-when-GL-is-off.patch`: 2D resources go to Rutabaga2D whenever it exists beside virglrenderer |
| steamac KosmicKrisp 0016, 0018, 0020, 0021 rejected | written on steamac's 0001 to 0015 and another Mesa commit | hunks merged by hand, authors kept, `spike/gpu/kosmickrisp-patches/` (`mtl_new_texture_view_with(..., false)` replaces a helper this Mesa lacks); `build-kosmickrisp.sh` applies them. They did not change the Zink result. |

### Other findings

- A window resize during the run (the owner dragged the edge) sent `krun_display_resize` 2876x1800, 2314x1564 and 1812x1380, each returning 0. kmscube does not follow mode changes, so it is untested whether the guest takes the new mode: that is milestone C.
- The window log prints the centre pixel and the number of lit bytes in the middle row of the latest frame each second. That is how the empty frames were found; it stays as the host side of a pixel check.
- The pointer cursor and evtest were not reached.

### What blocked the next step on upstream

Zink with Venus. Without dma-buf and modifier emulation in virglrenderer, a stock desktop on this stack runs on llvmpipe at best (the 2D path now works for that), which is not the goal of step 4.

## Step 3 on steamac's virglrenderer

Decision after the first pass: build steamac's virglrenderer for the spike instead of porting its emulation. `spike/gpu/build-virglrenderer-fork.sh` reproduces steamac `host/virglrenderer/build.sh`: UTM's fork `5d26f605` merged with upstream `aafa9bd2` (steamac's `merge-resolve.py`), then its 24 patches, into `$S/out-fork` (27 s, `libvirglrenderer.1.dylib` 1.80 MB). The upstream build in `$S/out` is untouched. `build-libkrun.sh OUT=$S/out-fork` links a second libkrun against it. `run-window.sh` now runs on the fork by default (`upstream` as third argument for the first setup). The fork opens the driver by path (its patch 0013, `VKR_VULKAN_DRIVER`), so no Vulkan loader is needed; this replaces the step 2 choice of loader plus ICD file. KosmicKrisp is the build with steamac 0016 to 0021.

**Result: milestones A and B pass on Zink over Venus. In C the guest mode follows the window, but Weston keeps its old mode.**

| Pass mark | Result |
|---|---|
| A: cube in the window | **Pass on Zink.** `research/gpu-spike/cube.png`, looked at. Corner pixel `808080` in the host frame equals kmscube's clear colour (0.5 grey), checked every second in the window log. |
| A: Venus extensions | `VK_KHR_external_memory_fd`, `VK_EXT_external_memory_dma_buf`, `VK_EXT_image_drm_format_modifier` all listed |
| A: driver | `eglinfo -B` (GBM and surfaceless) and kmscube: `zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro) (MESA_KOSMICKRISP))` |
| A: kmscube at least 60 fps | **1665 fps** at 2880x1800 on Zink; the window shows 118 frames a second |
| A: copy plus upload under 4 ms | **2.00 ms** average in the first two minutes; then **9.5 ms**, about 95 frames a second, for most of the 10-minute run (see below) |
| B: keys and click | **Pass.** `KEY_T`, `KEY_U`, `KEY_G` press and release on "Tug keyboard", `BTN_LEFT` press and release on "Tug pointer" (`research/gpu-spike/evtest-*.log`). All events were posted to the app's pid with `CGEvent`; the owner's keyboard and pointer were not used. |
| B: pointer range | **Pass.** ABS_X 655 to 32744 and ABS_Y 655 to 32731 over a corner-to-corner sweep in 50 steps (the first point, 0, is not reported because evdev drops a value equal to the start value of 0) |
| C: mode within 1 s | **Pass for the mode list.** Dragging 1440x900 to 1200x800 points sends 2832x1780, 2712x1730, 2592x1680, 2472x1630 and 2400x1600. Each appears as mode #0 in the guest within one `modetest` loop tick (0.33 s); 2400x1600 appeared 1.37 s after the drag began, about 0.3 s after the last resize. |
| C: picture fills without stretching | **Fail.** Not stretched (aspect-fit), but letterboxed: Weston 15 updates its connector on hotplug and keeps scanning out 2880x1800 (`weston-before.png`, `weston-after.png`) |

| Milestone D | Zink | llvmpipe (`soft`) | Idle guest |
|---|---|---|---|
| kmscube at 2880x1800 | 1665 fps | 168.5 fps (167 on upstream) | |
| App CPU, one core = 100 % | 157 % | 427 % | 6.5 % (fbcon cursor, 5 frames a second) |
| App memory (physical footprint) | 2453 MB after 1 min, 2435 MB after 10 min | 2403 MB | 519 MB |

The 9.5 ms: the timed span includes waiting for the previous Metal command buffer, and the guest's uncapped kmscube (1665 fps) keeps the same GPU busy through KosmicKrisp. The rise came at about 165 s, a minute after the owner resized the window, so the resize is not the obvious cause. On llvmpipe, which leaves the GPU idle, it stayed at 2.1 ms. A product build should time the copy alone and pace the guest to the display.

### Changes and failures on the way

| Failure | Cause | Fix |
|---|---|---|
| evtest logs empty | output lost through the docker attach stream when `timeout` kills the container | evtest writes into a mounted results folder, line-buffered (`stdbuf -oL`); the guest waits only for the evtest jobs, not the background kmscube |
| Click never reached the view | a posted mouse-down had no target window (AppKit got window 0) and the window ignores the first click while the app is inactive | injector (`spike/gpu/post-input.swift`) sets click state 1, the window number (private event field 51) and the window-relative location (`CGEventSetWindowLocation`); the view accepts the first mouse, so a click goes to the guest even when the app is not frontmost |
| Guest mode list never changed | `modetest` is not DRM master while Weston runs (read-only probe), and Weston learns about hotplugs from udev, which the container lacked; kernel uevents only reach the guest's own network namespace | the Weston container runs `systemd-udevd` and shares the guest's network namespace (the guest still has no network device); the loop stamps lines with `/proc/uptime` and logs four modes |
| A resize sent while the guest boots is lost | sent before the guest's virtio-gpu driver was up; patch 0007 does not keep it, and the guest came up at 2880x1800 | not fixed; noted for step 4 |

Spike patch 0101 is not needed with the fork: the fork refuses GL resources, so steamac's 0001 falls back to Rutabaga2D as written. The llvmpipe cube shows on the fork without 0101 (checked on a screenshot). `build-libkrun.sh` applies 0101 only to the upstream build.

MoltenVK with the fork was not tried: it was the fallback only if Zink still refused. Homebrew's MoltenVK lacks MoltenVK PR #2834, which the fork needs for imports into non-host-visible memory.

Cursor: kmscube and Weston showed no guest cursor, and the Mac arrow never changes shape. From code reading, steamac 0003 drains the cursor queue and drops it; Tug's cursor-plane patch (section 4.3 item 1) is still to write.

### What blocks step 4

Nothing on the graphics path: Zink on Venus over KosmicKrisp scans out at 2880x1800. Open items:
- the compositor must switch modes on hotplug (GNOME and KDE do; Weston 15 did not);
- resizes sent before the guest's virtio-gpu driver is up are lost;
- the cursor plane;
- steamac's virglrenderer fork instead of upstream (UTM's fork plus 24 patches) becomes a Tug dependency.
