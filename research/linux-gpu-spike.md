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

## Step G1: SuperTuxKart in the window

Plan: `research/linux-gpu-game-plan.md`. Run on 2026-12-09 on steamac's virglrenderer fork and the patched KosmicKrisp, as step 3 ended.

**Result: all four milestones pass.** SuperTuxKart 1.5 from Fedora 44 runs in a Tug guest behind gamescope 3.16.31 on the DRM device, draws with its Vulkan renderer on `Virtio-GPU Venus (Apple M4 Pro)`, plays its music through the Mac's speakers, and takes the keyboard and the pointer. Scripted one-lap races run to the end on every renderer.

What was built:
- Image `spike/gpu/fedora-game` (`tugspike/fedora-game:44`, 1.1 GB tar): every package of the plan resolved under its own name.
- Guest mode `game` in `guest-spike.sh`: loads the image, runs `game.sh` from the share in a loop (one session, read again each time, settings in `share/game.env`), and runs any `share/cmd.sh` it finds once, output in `results/cmd.log`. That gave a way into the running guest without a reboot or a network.
- `game.sh`: gamescope `--backend drm -W 2880 -H 1800 -w <game size> -h <game size> -S fit`, STK `--fullscreen --screensize=<game size>`, udevd in the container as for Weston in step 3, `LIBSEAT_BACKEND=noop`, STK's settings in `share/stk-config` (survive restarts; the renderer is chosen there, `render_driver`). cage, Weston and SDL on KMS are in the script but were not needed.
- libkrun: steamac 0009, 0011, 0012, 0018, 0019, 0021, 0023, 0025 all applied on Tug's 25 plus the GPU set with no rejects. The build needed one function from steamac 0008 (`set_thread_qos_user_interactive`, called by 0009's CoreAudio threads), taken alone as `spike/gpu/sound-qos-helper.patch` with its author; the vCPU and GPU-worker parts of 0008 are left out. Features `blk,net,gpu,input,snd`, build 7 s incremental. `build-libkrun.sh` now installs by rename.
- Kernel: no change. `gpu.fragment` already sets `CONFIG_SOUND`, `CONFIG_SND`, `CONFIG_SND_VIRTIO`, and `Image-gpu` has them (the step 2 note about `CONFIG_SOUND=n` was `tug.fragment`'s line, overridden).
- Window: virtio-snd device, a playback tap that logs frames and peak per second, host gain 0.2 (`SPIKE_VOLUME`), a relative pointer mode (`SPIKE_POINTER=relative`, on for mode `game`), and the double mouse-moved delivery removed (tracking area and `acceptsMouseMovedEvents` both delivered each move; harmless for absolute positions, doubled relative motion).
- `post-input` gained `keys <codes>` and `click <x> <y>`; `race.sh` runs one scripted race and collects STK's log, the window's lines and the app's CPU and memory; `race-summary.py` prints the numbers.

### Milestone 1: on screen

| Pass mark | Result |
|---|---|
| Menu in the window | **Pass.** `research/gpu-spike/stk-menu.png`, from `screencapture -l` of the window, looked at |
| Venus named | **Pass.** STK: `Vulkan renderer: Virtio-GPU Venus (Apple M4 Pro)`, driver 26.2.8; gamescope: `selecting physical device 'Virtio-GPU Venus (Apple M4 Pro)'`. On OpenGL: `zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro) (MESA_KOSMICKRISP))` |
| Arrows and Return | **Pass.** Moved through the privacy question, the Create User tabs and buttons, the login screen and the tutorial question, each step checked on a screenshot. Posted to the app's pid. |

gamescope worked first time; it composites (it cannot scan out the client buffers: `Cannot import FB to DRM ... not supported for scan-out`, harmless), and it fills the window at any game size, so step 3's letterbox does not arise.

Findings:
- **Zink on Venus over KosmicKrisp gives STK only OpenGL ES 2.0.** STK warns that the driver is very old and falls back to its fixed pipeline. Its Vulkan renderer has no such limit, so `render_driver="vulkan"` is the setting to ship. Desktop GL apps that need GL 3+ on Zink will meet the same ceiling (KosmicKrisp feature gaps; `have_EXT_custom_border_color` is the one Zink names).
- **Typed text does not arrive.** Keys reach STK (`--keyboard-debug` logs them) but SDL produces no text events (sdl2-compat on SDL3, under Xwayland in gamescope), so a name cannot be typed. Worked round with `USER=Tux`, which STK puts in the name field.

### Milestone 2: sound

| Pass mark | Result |
|---|---|
| `aplay -l` lists the card | **Pass.** `card 0: SoundCard [VirtIO SoundCard], device 0: virtio-snd [VirtIO PCM 0]` |
| `speaker-test -t sine -f 440 -l 1` plays | **Pass.** 48 kHz, 2 channels, both channels in turn; the tap saw about 48,000 frames a second at peak 0.800, with no underrun lines in speaker-test's output |
| Heard on the Mac | **Reached the output, not checked by ear.** While it played, coreaudiod held `audio-out BuiltInSpeakerDevice`. The tap is before host gain, so it proves the stream reached libkrun's CoreAudio backend, and the assertion that the speakers ran. Left to the owner's ear. |
| STK menu music | **Pass.** OpenAL plays continuously: 48,000 frames a second, peak 0.27 (STK's music volume 0.268) |

Deviations: libkrun's virtio-snd offers no mixer controls (`amixer scontrols` is empty), so the low volume is a host gain of 0.2 set by the window, not a guest mixer at 20 percent. Fedora's ALSA default goes to PipeWire, which is not running (first attempt: `Playback open error: -112, Host is down`), so the container's `~/.asoundrc` points the default at `plughw:0` and OpenAL uses ALSA directly (`ALSOFT_DRIVERS=alsa`); no sound server.

### Milestone 3: playable

| Item | Result |
|---|---|
| Keys | **Pass.** Up, Down, Left, Right, Space, N, V arrive as `KEY_UP` ... `KEY_V` on the guest keyboard (`evtest`, posted to the app's pid); Escape is in the map (Mac 53 to `KEY_ESC`) but was not posted, to keep the menu. No key had to be added. |
| Pointer | **Pass, relative.** gamescope ignores absolute motion: libinput reports `POINTER_MOTION_ABSOLUTE` from the step 3 pointer, but gamescope's `wlserver.cpp` listens only to `motion` (unaccelerated deltas), `button`, `axis` and `frame`. The window now sends REL_X and REL_Y deltas in guest pixels for gamescope; hover and clicks on STK's buttons then work (Login OK, the tutorial No, checked on screenshots). The guest cursor and the Mac cursor are separate and can drift apart at the edges; pointer lock is still not needed for STK. |
| Controller | Out of scope. |
| Scripted race | **Pass.** `--profile-laps=1 --numkarts=5 --track=lighthouse --seed=1`: all karts AI-driven, STK prints its profile and exits. Every race ran to the end with exit 0, no VMM abort, no device-lost line, no hang. |

### Milestone 4: numbers

One run each, lighthouse, 5 karts, 1 lap (llvmpipe: 30 s), gamescope output 2880x1800 at 60 Hz. STK's average is its own profile; the 1 percent low is from its per-frame times (`--fps-debug`) while the race clock runs. MangoHud loaded into STK but wrote no log (with `autostart_log` and with `log_duration`), so STK's own numbers are used.

| Render size | Renderer | Level | STK average | 1 % low | Longest frame | Window frames a second | Copy + upload | App CPU avg (max) | App footprint max |
|---|---|---|---|---|---|---|---|---|---|
| 1440x900 | Vulkan (Venus) | default | 119.1 | 61.3 | 18 ms | 71.3 | 2.00 ms | 71 % (193) | 5.85 GB |
| 1920x1200 | Vulkan (Venus) | default | 119.0 | 63.6 | 17 ms | 70.2 | 1.54 ms | 77 % (205) | 5.85 GB |
| 2880x1800 | Vulkan (Venus) | default | 119.0 | 67.5 | 18 ms | 69.1 | 1.48 ms | 85 % (189) | 6.09 GB |
| 1920x1200 | OpenGL ES 2.0 on Zink | default (fixed pipeline) | 118.6 | 60.8 | 18 ms | 72.7 | 1.43 ms | 82 % (161) | 6.59 GB |
| 1920x1200 | llvmpipe | lowest | 107.1 | 11.2 | 107 ms | 18.0 | 1.27 ms | 369 % (465) | 5.54 GB |

Raw lines: `research/gpu-spike/g1-races.txt`.

- **Every GPU row sits at STK's default cap of 120 fps** (`max_fps="120"`), even at 2880x1800, so the GPU's headroom is not measured here; a run with the cap lifted would measure it. The 1 % lows near 60 fps and the longest frames of 17 to 18 ms are one 60 Hz refresh: frames waiting on gamescope's flip, not stalls.
- **Shader compilation:** no stutter seen. The longest frame in any GPU race was 18 ms and it came 19 to 48 s into the race, not when new things first appeared.
- **llvmpipe:** STK's loop says 107 fps, but only 18 frames a second reached the window, with frames up to 107 ms; the 4 vCPUs are saturated (369 % app CPU). Venus is the only usable path.
- **Copy plus upload stays at 1.4 to 2.0 ms** at every size, with a single 5 ms peak. A capped and display-paced game avoids step 3's rise to 9.5 ms, which came with an uncapped 1665 fps kmscube keeping the GPU busy; so that rise was the wait for the previous Metal command buffer under a saturated GPU, as suspected. No further cut was needed.
- The window shows about 70 frames a second while gamescope runs at 60 Hz; not explained (more flushes than flips).
- **App memory is high: 5.7 GB physical footprint at the menu, up to 6.6 GB in a race,** against 2.45 GB with kmscube in step 3. The VM has 4 GiB; the rest is not itemised, most likely host-side Vulkan allocations for STK's textures and gamescope's buffers. Worth an itemised look before the bundle.
- Killing a session logs `vkr: resource ... destroyed while ring ... uses it (CS error)` for each client: teardown noise, no effect on the next session.

### How to start and quit

- Start: `spike/gpu/run-window.sh game` (rebuilds the window app, the guest root copy and, if the image changed, its tar). The game starts at the login screen: Return or a click on OK, then No to the tutorial.
- Start a measured race in the running VM: `spike/gpu/race.sh <label> <WxH> <vulkan|opengl> <zink|llvmpipe>`.
- Quit: close the window (Cmd-Q), which stops the VM. Leaving STK from its own menu only ends the session; the guest starts a new one after 2 s.

### What the next game step needs

- **Relative mouse with pointer lock** for games that look with the mouse: a locked Mac cursor (`CGAssociateMouseAndMouseCursorPosition`) sending raw deltas, which the relative mode here already sends.
- **Text input** through SDL under gamescope (find whether SDL3's X11 text path or a Wayland client with `--expose-wayland` gives characters).
- **Game controller:** a virtio-input gamepad device fed from GameController.framework.
- **Steam and x86 games:** Steam is x86-only on Linux, so FEX (Tug already ships it for containers) with its thunks for Vulkan and GL, then Proton under FEX for Windows games.
- A frame-rate run with STK's cap lifted, and an itemised memory account.
- Display pacing: the window should show one frame per guest flip, and the guest should be paced to the Mac's refresh (120 Hz on this Mac's display; gamescope picked 60 Hz from the EDID's first mode).

## Step G2: one cursor, 120 Hz, and game input

Run on 2026-12-09 in the same VM and stack as G1, window app rebuilt; no libkrun, kernel or image change.

**Result: the cursor follows the Mac pointer exactly, the window shows 119 to 120 frames a second, typing and key repeat work through injected events.** One gap: after a resize to 1000x620 points the guest cursor is not drawn (clicks still land).

### Cursor

gamescope's pointer path only takes relative motion, but its touch path takes absolute positions: `wlserver_touchmotion` maps a 0..1 touch point through the output size and the game window's offset and scale, and in touch mode 0 (hover) it only warps the cursor, no click. So the window now has a third virtio-input device, "Tug touch" (BTN_TOUCH, ABS_X, ABS_Y, INPUT_PROP_DIRECT; udev tags it `ID_INPUT_TOUCHSCREEN`, libinput lists it with capability `touch`), and gamescope runs with `--default-touch-mode 0`. Buttons, wheel and relative motion stay on "Tug pointer".

Two modes, in `window/Sources/TugGpuSpike/Pointer.swift`:
- **Following (default, `SPIKE_CURSOR=follow`).** Over the picture, each Mac move is a touch position as a fraction of the picture rect; the touch is put down on the first move and lifted when the pointer leaves the picture. The Mac arrow is replaced by a blank cursor over the picture (a cursor rect), so only gamescope's cursor is seen. Window and gamescope scaling cancel out, because both sides work in fractions of the same output.
- **Captured (`SPIKE_CURSOR=capture`: a click in the picture captures; in following mode Control+Option captures).** The Mac pointer is parked over the guest cursor, hidden and detached (`CGAssociateMouseAndMouseCursorPosition(0)`), and deltas go out as REL_X/REL_Y scaled by game pixels per point (`game_size` from `share/game.env` over the picture width). The deltas are `kCGEventUnacceleratedPointerMovementX/Y` when macOS fills them, else the event's own deltas (a trackpad, posted events); `SPIKE_RAW_MOTION=0` forces the accelerated ones. The title reads "pointer captured, Control+Option releases it". Control+Option releases and puts the Mac pointer where the guest cursor is. Losing key, minimising, the app resigning active and quitting always release; `atexit` and handlers for SIGTERM, SIGINT, SIGHUP, SIGQUIT, SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP and SIGFPE re-associate and show the cursor. A SIGKILL cannot be caught; that case was not tried.

Checked with events posted to the app's pid (posted mouse moves reach the view only while the app is active, so the window was brought to the front):

| Window content | Guest output | Wrench icon at | Cursor tip vs the posted point | Click |
|---|---|---|---|---|
| 1440x900 | 2880x1800 | 872, 860 | 1 px right and down at 2x, half a point (`g2-follow-1440-tip.png`) | Options opened |
| 1000x620 | 2000x1240 | 605, 592 | **cursor not drawn** (`g2-follow-1000-tip.png`) | Options opened (`g2-follow-1000-click.png`) |
| 1200x900 | 2400x1800 | 727, 792 | 1 px, half a point (`g2-follow-1200-tip.png`) | Options opened |

gamescope follows the window's mode changes now (it picks `2000x1240@120Hz` and so on at each hotplug), unlike Weston in step 3. At 2000x1240 the cursor stayed invisible on a second try; not chased further. Captured: Control+Option, then 200 by 100 points of relative motion in 20 steps, moved the guest cursor 200 by 100 points within 2 points (`g2-captured-tip.png`, title in `g2-captured-title.png`); Control+Option released and the Mac pointer landed on the guest cursor. Capture, then a key left down, then another app made active: the window log says released, and libinput shows the held keys released at that moment.

**Default: following.** It is exact on the sizes the window opens at, STK is driven by menus and keys, and a pointer that never disappears cannot be lost. Captured is one chord away for games that look with the mouse.

### 120 Hz

`krun_display_set_refresh_rate(ctx, 0, refresh)` before start, with `refresh` the main screen's `maximumFramesPerSecond` (120 here, `SPIKE_REFRESH` overrides); steamac 0015 and 0016 were already in. gamescope gets `-r 120` (`refresh=` in `game.env`) and logs `selecting mode 2880x1800@120Hz` and `refresh cycle: 8.33ms`. The window no longer draws on each guest flush: a `CAMetalDisplayLink` at the screen's rate takes the newest finished guest frame, if there is one, uploads it into one of two textures (so the upload never waits for the draw of the frame before) and presents it in that refresh; with no new frame it presents nothing. The guest flushes about 1.5 times per frame (176 flushes a second against 120 frames), which is where G1's 70 a second on a 60 Hz output came from.

Scripted race as in G1 (lighthouse, 5 karts, 1 lap, Vulkan on Venus), window 1440x900, one run each:

| Game size | STK cap | STK average | Window frames a second | Window 1 % low | Copy + upload | App CPU avg | App footprint max |
|---|---|---|---|---|---|---|---|
| 2880x1800 | 120 | 119.1 | 119.1 | 66.3 | 1.36 ms | 137 % | 6.45 GB |
| 1920x1200 | 120 | 119.2 | 119.5 | 62.1 | 1.27 ms | 129 % | 6.31 GB |
| 2880x1800 | `max_fps` 1000, `swap-interval-vsync` 0 | 119.1 | 118.1 | 46.6 | 1.37 ms | 136 % | 6.62 GB |

Raw lines: `research/gpu-spike/g2-races.txt` (one more line, `max_fps` alone, gave the same 119.0). The window's 1 % low is from the time between frames shown during the race: the slowest 1 % are 15 to 16 ms, a refresh shown twice, as two unsynchronised 120 Hz clocks drift past each other. STK's own "1 % low" in the raw lines is above its average because `--fps-debug`'s `dt` is the frame's own work, without the wait for the swapchain; it is not a frame rate. A first 1920x1200 run had an 819 ms stall caused by `vmmap` suspending the app to read it; it was set aside and the race run again.

**Lifting the cap shows nothing more:** gamescope's WSI layer paces STK to the 120 Hz output even with vsync off. The spare is in STK's own frame work at 2880x1800: median about 2.2 ms, slowest 1 % 6.6 ms, so about three times the GPU and CPU time a 120 Hz frame needs. Seeing it as frames would need gamescope's immediate flips or a run without its WSI layer.

### Text and keys

- Injected typing works: posted clicks on the kart search field, then posted `t`, `u`, `x` and an `a` held 1.6 s, give `tuxaaaaaaaaaaaaaaaa` (`g2-typed.png`). G1's failure was arrow-key focus, not the event path: STK starts text input when the field is clicked.
- Held keys repeat in the guest (gamescope: 25 a second after 600 ms), so the window now drops the Mac's own repeats (G1 forwarded them as value 2, which libinput ignores anyway).
- Modifiers are tracked by their left and right device bits instead of toggling on each flagsChanged, Caps Lock sends a press and release per change, and every key and button still down is released when the window loses key.
- The key map gained punctuation, Forward Delete, Home, End, Page Up and Down, and F1 to F12.

### Memory

During the 2880x1800 race, `footprint` says phys_footprint 5.9 to 6.4 GB, and its regions:

| Part | Size | Real? |
|---|---|---|
| Guest RAM (4 GiB, 32 shared regions of 128 MB) | 3.3 GB dirty in its VM object (`--vmObjectDirty`), of which 2.05 GB mapped resident in the app and 0.25 GB compressed | Real. Guest pages once touched never go back: there is no balloon or free page reporting, and the guest loads the 1.1 GB image tar on every boot, which fills its page cache |
| 8 GiB GPU address window | 64 regions of 128 MB, 0 bytes resident | Address space only |
| Metal (virglrenderer, KosmicKrisp, the window) | IOAccelerator 284 MB, unmapped graphics 185 MB, IOSurface 101 MB (three 21.7 MB drawables and others) | Real: the game's textures and buffers, the drawables |
| malloc | about 0.3 GB, including the three 20.7 MB guest frames | Real |
| Not in any region | about 2 GB of phys_footprint (6.37 GB against 4.07 GB of VM objects); `--unmapped` finds no owner | Unexplained. G1's llvmpipe race had the same total (5.5 GB) with no GPU work, so it is not GPU memory; it tracks guest memory use (writing 512 MB into a guest tmpfs added 129 MB to phys_footprint with no region growing). Likely the hypervisor's charge for guest pages |

What can be cut: guest RAM touched by the image load (load from a persistent store instead of `docker load` each boot, or free page reporting so freed pages go back), and a guest smaller than 4 GiB once STK's real need is known. No setting was changed: neither cut is both safe and obvious in the spike.

### Changes

- Window: `Pointer.swift` (modes, capture and release), touch device and input properties in `Input.swift`, display-link pacing and two textures in `main.swift` and `Renderer.swift`, refresh rate and game size in `Machine.swift`, key handling as above.
- `game.sh`: `refresh=120`, `-r`, `--default-touch-mode 0`. `run-window.sh`: `SPIKE_CURSOR`.
- `post-input`: `move`, `tap`, `nudge`, `hold`, `strand`, `chord`. `race-summary.py`: the window's numbers over the race only, and its 1 % low.

### Left for a person

- How following and captured feel with a real mouse and a trackpad, and the speed of captured motion with raw deltas on a high-resolution mouse.
- Whether the pointer comes back after the app is killed with SIGKILL.
- Why gamescope draws no cursor at a 2000x1240 output.

## Step G3: memory

Run on 2026-12-09 in the same stack as G2. No libkrun, kernel or image change; the window app, the guest script and the launcher changed. Numbers are `phys_footprint` (Activity Monitor's Memory) from `footprint`, one run each; raw lines in `research/gpu-spike/g3-memory.txt`. The window now logs the kernel's own counters every 5 s (`memory footprint ...`: guest RAM blocks from the purgeable ledger, which also holds about 45 MB of Metal's own purgeable memory, the graphics ledger, internal, compressed, peak), and `spike/gpu/memory.sh <label> [quick]` records footprint, `vmmap --summary` (not with `quick`, it suspends the app) and the guest's meminfo.

**Result: 5.8 GB at the menu and 6.2 GB mid-race before; 1.5 to 1.7 GB at the menu and 2.1 GB mid-race after. Every part is named.**

| Point | Before (4 GiB) | After (2 GiB) |
|---|---|---|
| Idle: mode `idle`, 60 s after start | 532 MB | 427 MB |
| Menu, 45 s after start | 5824 MB | 1720 MB |
| Menu, 150 s after start | no change (nothing is given back) | 1517 MB |
| Mid-race, 2880x1800 | 6160 MB | 2089 MB |
| 90 s after the race | stays at the race's level | 1553 MB |

### The 2 GB no region named

It was guest RAM counted twice. Tug's patch 0015 is in the spike's libkrun (`map_fresh_blocks` uses purgeable `mach_vm_allocate`), but it only acts when free page reporting is in mode "replace": that mode maps guest RAM as 128 KiB purgeable blocks, which XNU charges once each. Without it guest RAM is one anonymous mapping, charged once in the VMM's address space (footprint's `Untagged`) and once more in the guest's stage-2 space, which is in no region. Before, at the menu: regions 3175 MB (`Untagged` 2338 MB, the VMM's view of guest RAM), phys_footprint 5824 MB, so 2649 MB was outside every region. With the mode on, the outside part is 0 MB at idle and 50 to 57 MB with the game running, flat from menu (272 MB of `IOAccelerator`) to mid-race (539 MB). So nothing that steamac's patches add maps memory a second time: the Venus blobs that 0002 maps into the guest with `hv_vm_map`, the shm and IOSurface memory virglrenderer exports and the display's frames would all grow that gap with the race's extra 270 MB of Metal memory, and it does not grow. The 50 MB appears when the game starts and was not traced further.

### What the app holds now

| Part | Idle | Menu (150 s) | Mid-race | Note |
|---|---|---|---|---|
| Guest RAM (`Untagged`, purgeable blocks) | 133 MB | 634 MB | 876 MB | guest used (MemTotal minus MemAvailable): 98, 344, 432 MB at its race peak; the rest is page cache and free pages not yet reported |
| Metal: `IOAccelerator (graphics)` | 44 MB | 272 MB | 539 MB | the game's and gamescope's textures and buffers in KosmicKrisp, and the window's two 20.6 MB upload textures |
| Metal: owned unmapped (graphics) | 98 MB | 188 MB | 188 MB | Metal heaps and caches of virglrenderer and KosmicKrisp |
| Metal: `IOSurface` | 40 MB | 101 MB | 101 MB | five 20.1 MB surfaces at the 2880x1800 output, the window's drawables among them |
| malloc | 99 MB | 252 MB | 302 MB | three 20.7 MB guest frames in `Malloc Large`, the rest virglrenderer and Mesa |
| Other regions | 13 MB | 19 MB | 26 MB | owned unmapped, data, stacks, page table |
| Outside any region | 0 MB | 51 MB | 57 MB | see above |

Metal is what the design asks for: per output-sized image 20.7 MB, and the app holds ten (three CPU frames, two textures, five IOSurfaces). A resize to 1000x625 points took IOSurface from 100.7 to 49.0 MB, `IOAccelerator` from 273.8 to 252.8 MB and malloc from 296 to 266 MB; back at 1440x900 they were 100.7, 273.8 and 296.5 MB again, so nothing from an earlier size is kept.

### Changes and what each saved

1. **Free page reporting in mode "replace"** (`Machine.swift`: `krun_set_balloon_free_page_reporting_mode`, and `page_reporting.page_reporting_order=5` on the kernel command line, as tugd does), plus Tug's agent rule in the guest (`give_back_memory` in `guest-spike.sh`): every 30 s with no disk reads, page cache no process maps is reclaimed through `memory.reclaim`, and compaction runs when 64 MB more lies in free blocks smaller than 128 KiB. Counting guest RAM once took the menu from 5824 to about 3000 MB at once; with the image still loaded on that boot the footprint went 3232 MB peak, 2952 MB, then 2307, 1731 and 1509 MB 60 to 75 s after start, when the first reclaim dropped the tar's pages. After a race it falls back to the menu's level within 90 s (2089 to 1553 MB).
2. **No image load at boot.** Docker's data was already on the persistent data disk; the guest now loads the tar only when the image id differs from `share/fedora-game.id`. It had been loaded on every boot also because `docker build` added BuildKit provenance with a build time, so the image id, and with it the 1.1 GB tar the launcher saves, changed on every start; `--provenance=false` keeps the id while nothing changes. Boot to the menu (open to STK's first `GrandPrixManager` line) went from 4.6 s to 2.9 s; at 4 GiB, with free page reporting on in both, the boot peak went from 3232 to 1879 MB and the menu at 45 s from 2952 to 1858 MB.
3. **2 GiB guest** (default in `Machine.swift` and `run-window.sh`, `SPIKE_MEMORY_MIB` overrides). STK needs little guest RAM because its textures live on the Mac through Venus: the guest's peak used without cache in a race was 508, 497 and 445 MB at 4, 3 and 2 GiB. Frame rate and race time did not change:

| Guest | STK average | Window frames a second | Copy + upload | Race session | Mid-race |
|---|---|---|---|---|---|
| 4 GiB | 118.8 | 118.6 | 1.35 ms | 51 s | 2137 MB |
| 3 GiB | 118.8 | 119.7 | 1.35 ms | 46 s | 2174 MB |
| 2 GiB | 118.8 | 119.9 | 1.35 ms | 45 s | 2164 MB |

Only touched pages count, so the size mostly caps the worst case; the menu settled at 1630 MB with 4 GiB and 1517 MB with 2 GiB (smaller page map and fewer free scraps).

### Final race

`race.sh` as in G2: lighthouse, 5 karts, 1 lap, Vulkan on Venus, 2880x1800, window 1440x900, 2 GiB. STK average 118.8 fps (G2 119.1), window 117.3 frames a second over the race with every whole second at 119 to 121, copy plus upload 1.36 ms (G2 1.36), app CPU 136 % (G2 137 %), footprint at most 2094 MB (G2 6450 MB). The window's 1 % low (38.5) comes from the first and last partial seconds of the run the summary counts as the race (51 and 70 frames), not from the race itself. A race session took 42 s before and 44 to 51 s after: the reclaim drops STK's files from the guest's cache at the menu, so the race start reads them again from the data disk, which the Mac caches.

### What was not cut, and what would cut it

- **Guest page cache during play (200 to 450 MB):** reclaimed only after 30 s without disk reads, as in Tug's agent. Dropping it sooner would make every race start read STK's data again.
- **The window's frame copies (62 MB of CPU frames, 41 MB of textures, and the 1.36 ms copy):** a product display path would have the guest's scanout land in memory Metal can read as a texture (a `MTLBuffer` made with `bytesNoCopy` over a page-aligned frame), which needs the frame kept until the GPU has drawn it. Not done in the spike.
- **The game's Metal memory (270 to 540 MB) and the Metal caches (190 MB):** what STK and gamescope ask for; it falls back to 270 MB when the race ends.
- **The 50 MB outside any region:** not named; constant during play.
- Tug itself already has all three changes for its Docker VM (balloon mode, 0015, the agent's reclaim); a product GPU guest needs the same three, plus images kept on the data disk.

## Step 4: a stock desktop

Run on 2026-12-10 on the stack G3 ended with (steamac's virglrenderer fork, patched KosmicKrisp, libkrun with the G1 set). **Stopped part way through: the owner closed the Mac.** Done: EFI boot, network, first-boot setup, cursor, renderer, overview and drag at 2880x1800, glmark2 and vkmark, memory checks. Not done: sound and video, the 1920x1200 window numbers, live resize at three sizes, the 15 minute session, the idle page-cache setting.

### What was built

- Image: Fedora-Workstation-Disk-44-1.7.aarch64.raw.xz from dl.fedoraproject.org, SHA-256 `0361c131...05da18`, equal to Fedora's CHECKSUM file (its PGP signature was not checked: no gpg on this Mac). 13.7 GB raw, in `$S/fedora-desktop/download/`. Working copy `$S/fedora-desktop/disk.raw`: an APFS clone grown to 32 GB sparse; root partition 3 extended to the end in a Tug container (`sfdisk -N 3`; the image uses an MBR label, not GPT). btrfs grown in the guest.
- Window app: `SPIKE_DISK` with `SPIKE_FIRMWARE` boots a disk through `krun_set_firmware` (or `SPIKE_CMDLINE` with the spike kernel), disk with full sync. `SPIKE_NETWORK` starts a vmnet shared network (`Network.swift`, tugd's own cut down, its own subnet 192.168.245.0/24, so Tug's 192.168.205.0 is untouched) on `krun_add_net_unixgram`. No brew install: gvproxy and passt are not on this Mac, and TSI needs libkrun's own kernel.
- `run-window.sh desktop`: 4 CPUs, 6 GiB, display, keyboard, absolute pointer, sound, free page reporting (replace mode), share, network. `DESKTOP_KERNEL=1` would boot the disk's root with `Image-gpu` instead (not needed). Game modes unchanged.
- `post-input`: `type`, `drag` (120 moves a second), `super`.
- Guest scripts in `spike/gpu/`: `desktop-setup.sh` (ssh key, NOPASSWD sudo for tug, `console=hvc0 page_reporting.page_reporting_order=5`, `dnf upgrade`, glmark2, vkmark, mesa-demos, vulkan-tools), `desktop-gpu.sh` (cursor and autologin, section 4.5's file, the two fallbacks), `desktop-bench.sh`, `desktop-measure.sh` with `desktop-frames.py`, `desktop-memory.sh`, `desktop-reclaim.sh` (written, not yet run).

### Results

| Item | Result |
|---|---|
| EFI boot | **Pass.** `KRUN_EFI.silent.fd` boots the image's grub and its kernel 6.19.10 from virtio-blk on the first try (`desktop-efi-boot.png`); after the upgrade, kernel 7.3.8. A guest reboot ends the VM (libkrun has no reset), so every reboot is a power-off and a new start. |
| Network | **Pass.** vmnet shared, DHCP 192.168.245.2, `dnf upgrade` of 899 packages (2 GB), ssh from the Mac |
| First boot, no settings | **Pass.** GNOME's first-boot setup on software rendering at 2880x1800. The owner went through it by hand (user tug, password tugvm). |
| Cursor | GNOME's hardware cursor is invisible (the host drops the cursor plane; `desktop-first-boot.png`). Fixed with `MUTTER_DEBUG_DISABLE_HW_CURSORS=1` in `/etc/environment.d/40-tug-cursor.conf`: mutter draws it into the picture, all shapes (`desktop-cursor.png`). The Mac arrow stays hidden over the picture. |
| Blob alignment | Kernel 6.19.10 logs `blob ... is not aligned to the 0x4000 host page (guest ignores VIRTIO_GPU_F_BLOB_ALIGNMENT)` when a Venus client starts. 7.3.8 has no such line. A Fedora 44 image needs its updates before Venus works. |
| Renderer | **Pass for gnome-shell, with a gap.** With `MESA_LOADER_DRIVER_OVERRIDE=zink`: `eglinfo -B`: `zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro) (MESA_KOSMICKRISP))`; gnome-shell maps `libvulkan_virtio.so` and `libgallium` and holds `renderD128`. But Zink offers only **OpenGL 2.1 and ES 2.0** on this KosmicKrisp (no core profile; Zink warns `have_EXT_custom_border_color`). GTK 4 needs GL 3: `Unable to create a GL context`, so GNOME's About says **"Software Rendering"** (its probe asks GTK for GL) and WebKit disables acceleration. fastfetch names the GPU `Virtio-GPU Venus (Apple M4 Pro)` (`desktop-fastfetch.png`). The fallbacks were not tried: the shell is not on llvmpipe, and `GSK_RENDERER=ngl` needs GL 3 too. |
| Overview at 2880x1800 | **Pass: 92 frames a second while moving**, 1 % low 40 (25 ms frames, 2.4 % of them), 30 Super taps over 14 s; window CPU 69 %, copy plus upload 2.36 ms |
| Window drag at 2880x1800 | **Pass: 101 frames a second**, 1 % low 60, slowest 33 ms; 5 rounds over 10 s; app CPU 56 %, copy plus upload 1.65 ms. A first run posting 50 moves a second showed 51: input-limited. |

Benchmarks in the session, off-screen (`glmark2-wayland --off-screen -s`, `vkmark --winsys headless -s`), one run each:

| Size | glmark2 Zink on Venus | glmark2 `LIBGL_ALWAYS_SOFTWARE=1` | Ratio | vkmark Venus | vkmark lavapipe |
|---|---|---|---|---|---|
| 2880x1800 | 4095 | 152 | **27x (pass, 3x needed)** | 4202 | 136 (31x) |
| 1920x1200 | 1564 | 52 | 30x | 2125 | stopped |

Caveat on the software column: the session environment keeps `MESA_LOADER_DRIVER_OVERRIDE=zink`, so `LIBGL_ALWAYS_SOFTWARE=1` gave `zink Vulkan 1.4(llvmpipe ...)`, Zink over lavapipe, not plain llvmpipe (logged for 1920x1200; 2880x1800 ran the same way). A rerun should unset the override. glmark2 at 1920x1200 scoring below 2880x1800 on Zink is unexplained (one run each).

### Memory

Numbers from `desktop-memory.sh` (`footprint` plus the guest's meminfo):
- **Guest RAM is counted once:** footprint's regions add up to phys_footprint (6647 against 6649 MB after `dnf`), guest RAM in purgeable blocks (`guest blocks` 6148 MB). The G3 double count does not occur.
- **Free page reporting works with Fedora's kernel:** `virtio_balloon` is bound, `page_reporting_order` 5 after the kernel argument (9 before). Footprint falls: 6738 MB peak at boot to 4687 MB 3 minutes later on the idle software desktop, with the guest at MemFree 2239, Cached 2123, AnonPages 1259 MB. The 6.3 GB the owner saw was the first boot plus `dnf upgrade`, which touched all 6 GiB.
- What is left at idle is mostly page cache from boot (about 2.1 GB) and 1.3 GB of anonymous memory; nothing in Fedora drops cache when idle. `desktop-reclaim.sh install` adds a 30 s timer that, when the disk read under 1 MB since the last look, drops clean cache and compacts so free page reporting can return whole blocks (Tug's agent rule, simplified). **Not yet run;** no after number. With 1.3 GB anonymous memory at idle, 4 GiB looks enough for the desktop; not measured.

### Not done, in order

1. Sound: `speaker-test`, then `~/Videos/play.html` in Firefox (a 70 MB 1080p VP9 clip with sound is in `~/Videos`; autoplay allowed in `user.js`). App CPU and footprint idle and during the video.
2. `desktop-reclaim.sh once`, then `install`; idle footprint after, and after 10 minutes idle.
3. Window numbers at 1920x1200 (window 960x600 points), vkmark lavapipe at 1920x1200, software reruns without the Zink override.
4. Live resize at three sizes (GNOME followed the owner's resizes to 2182x1530, 1768x1128 and 1478x932 in this run; fill not checked on a screenshot).
5. The 15 minute session with Firefox, a terminal and Files.

## Step 5: apps on the GPU

Run on 2026-12-11 on the step 4 desktop. **Result: apps now draw on the GPU.** Zink over Venus offers OpenGL 3.3 core and ES 3.1 instead of 2.1 and ES 2.0, GTK 4 apps use their GL renderer, GNOME Settings names the Venus device, Firefox runs hardware WebRender.

### Cause

Two separate faults, in two layers.

1. **KosmicKrisp on the Mac had no transform feedback.** Zink exposes OpenGL 3.0 and ES 3.0 only with `VK_EXT_transform_feedback` (Mesa's `docs/drivers/zink.rst`, "OpenGL 3.0"). Upstream KosmicKrisp at `f8069bb2` already has geometry and tessellation shaders (steamac 0001 to 0004 and 0006 were merged upstream between steamac's base `ce576c29` and this commit) and fills in the transform feedback limits, but does not advertise the extension. Every other GL 3.x feature was present in the guest's `vulkaninfo` for the Venus device: `geometryShader`, `tessellationShader`, `dualSrcBlend`, `depthClamp`, `sampleRateShading`, `multiViewport`, conditional rendering, depth clip enable, vertex attribute divisor, robustness2. Venus and steamac's virglrenderer drop nothing here: once the host driver had the extension, the guest saw it with the same features (`transformFeedback`, `geometryStreams`, queries, draw indirect byte count).
2. **GNOME Settings never saw the Zink setting.** Its About page runs `/usr/libexec/gnome-control-center-print-renderer` with a cleaned environment (only `DISPLAY`, `WAYLAND_DISPLAY`, `XDG_RUNTIME_DIR` and switcheroo's `DRI_PRIME`; `cc-system-details-window.c`), so `MESA_LOADER_DRIVER_OVERRIDE=zink` from `environment.d` was dropped and Mesa fell back to llvmpipe, which Settings names "Software Rendering". With GL 3.3 alone the label stayed "Software Rendering".

Zink's `have_EXT_custom_border_color` warning is not a version gate; it only prints. Custom border colours sit behind `MESA_KK_EXPERIMENTAL` in KosmicKrisp and were left off.

### Fix

- `spike/gpu/kosmickrisp-patches/`: steamac 0005 and 0007 to 0015 (Willie Abrams, junminlee2004; authors and dates kept), applied in order before the existing 0016 to 0021. They were applied with `git am` on steamac's own base and cherry-picked onto `f8069bb2`. Four needed hand merges, each named in its patch: 0007 (upstream now calls `poly_nir_lower_gs` directly in asahi, and panvk is a new caller), 0009 (kk_draw's barrier block), 0010 (`mtl_barrier_after_encoder_stages` takes a visibility argument upstream, and `kk_compile_msl` an `apply_wa19` flag), 0015 (`docs/features.txt`). 0001 to 0004 and 0006 are not carried: they are upstream. `build-kosmickrisp.sh` builds it in about a minute; 0016 to 0021 applied on top without change.
- `host_device` takes extension names and prints whether the driver has each: `have VK_EXT_transform_feedback` on the new dylib, `MISSING` on the step 4 one.
- Guest: `desktop-gpu.sh zink` writes `/etc/drirc` with a `dri_driver` = `zink` rule for kernel driver `virtio_gpu` and removes `/etc/environment.d/50-tug-gpu.conf`. Mesa's loader reads the rule for every client of the device, whatever its environment. gnome-shell still maps `libvulkan_virtio.so` and `libgallium` with no override in its environment, and `LIBGL_ALWAYS_SOFTWARE=1` now gives plain llvmpipe.

### Results

| Pass mark | Result |
|---|---|
| `glxinfo -B` | **Pass at 3.3, not 4.x.** `OpenGL renderer string: zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro) (MESA_KOSMICKRISP))`, `OpenGL core profile version string: 3.3 (Core Profile) Mesa 26.2.8`, `OpenGL ES profile version string: OpenGL ES 3.1`. Step 4: 2.1 and ES 2.0. |
| Settings, About, System Details | **Pass.** Graphics: `zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro))` (`gpu-spike/desktop-about-venus.png`). Before the drirc rule, with GL 3.3 already working: "Software Rendering". |
| GTK 4 renderer | **Pass, GL.** `GSK_DEBUG=renderer` for gnome-text-editor, Nautilus and gnome-calculator: `Using renderer 'GskGLRenderer'` on an ES 3.1 context. Step 4: `Unable to create a GL context`, then software. |
| GTK 4 Vulkan renderer | Declined on its own: `Not using Vulkan: no dmabuf support`. GTK 4.22 (`gdk_vulkan_context_add_dmabuf_format`) counts only dmabuf modifiers other than `DRM_FORMAT_MOD_LINEAR`, and KosmicKrisp through Venus offers LINEAR only (35 formats, all `::0000000000000000`). Every other Vulkan feature GTK checks is there (dmabuf, ycbcr, semaphore import and export, timeline semaphores, incremental present). `GSK_RENDERER=vulkan` forces it and it runs: `Using renderer 'GskVulkanRenderer'`. Not a blocklist and not a device type check. |
| Firefox 161 `about:support` | **Pass.** `Compositing: WebRender` (not "WebRender (Software)"), GPU #1 `zink Vulkan 1.4(Virtio-GPU Venus (Apple M4 Pro) ...)`, WebGL 1 and 2 on the same. Hardware video decoding is blocklisted (`FEATURE_FAILURE_VIDEO_DECODING_TEST_FAILED`). Text in `gpu-spike/firefox-about-support.txt`. |
| gnome-shell on Zink | **Pass.** Maps `libvulkan_virtio.so` and `libgallium`, no override in its environment. |
| Overview at 2880x1800 | **Pass: 103 frames a second while moving** (step 4: 92 by the same count, frames in intervals of 50 ms or less), 1061 frames against 997, 2.3 % of frames at 25 ms or more (2.4 %). Whole-second average 56 against 71: this run's 30 Super taps took 18 s, not 14, so more idle seconds. |
| Window drag at 2880x1800 | **Not slower than software app rendering, below step 4's number.** The Settings window, 5 rounds over 10 s: 87.5, then 93.0 frames a second with GTK on GL; 94.4 with the same window on `GSK_RENDERER=cairo`. Step 4's 101 dragged a window it did not record, so the two runs differ in window as well as stack. Copy plus upload 2.1 to 2.7 ms (1.65). |
| Software baseline, rerun | `glmark2-wayland --off-screen -s 2880x1800` with no Zink setting and `LIBGL_ALWAYS_SOFTWARE=1`: renderer `llvmpipe (LLVM 22.1.8, 128 bits)`, **score 39** (step 4's 152 was Zink on lavapipe). Zink on Venus in the same session: **1773, 45x**. Logs in `gpu-spike/glmark2-*-step5.log`. |
| Zink score against step 4 | 1773 against 4095 at 2880x1800, every scene lower (build 1218 fps, jellyfish 4401). Not explained: this run was on battery (step 4's power state was not logged), Settings and Firefox had been open, and the GL 3.3 context and the new draw path in KosmicKrisp (`kk_gs_info` per draw) are both new. An A/B with the step 4 dylib (`$S/libvulkan_kosmickrisp.step4.dylib`) on mains power is the next check. |
| SuperTuxKart | **Skipped.** The game is in the game mode's own image, not on the desktop disk, and only one spike VM runs at a time. Its OpenGL renderer gets its version from the same host driver, so ES 3.1 is expected but not checked. |

### What is still short, and what would supply it

- **OpenGL 4.0:** the only missing GL 4.0 extension is `GL_ARB_texture_buffer_object_rgb32` (checked against Mesa's `compute_version` list in `eglinfo`). Zink needs R32G32B32 uniform texel buffers, which Metal lacks as a format. steamac 0042 emulates them as three R32 texels, but it sits on 0024 (texel offset alignment), 0028 to 0031 (sparse) and 0040 (residency); a port is a larger run than this step.
- **OpenGL 4.6:** also needs `GL_ARB_pipeline_statistics_query`; KosmicKrisp has `pipelineStatisticsQuery = false` (Metal has no such counters; steamac 0105 zeroes them instead).
- **GTK on Vulkan without forcing:** needs a non-LINEAR DRM modifier from KosmicKrisp through Venus. Metal's tiled layouts have no DRM modifier; a made-up vendor modifier would satisfy GTK but is not a spike change.
- `fillModeNonSolid` (steamac 0022) and custom border colours are Zink base requirements that only print warnings; not taken.

Left running: the desktop with Settings, About, System Details open. The session blanked and locked during the 2880x1800 benchmarks, so its idle delay is now 0 and the screen lock is off (`gsettings`, user tug; not in `desktop-gpu.sh`).
