# GPU spike, steps 1 and 2: Vulkan from a Tug guest on the Mac's GPU

Run on 2026-12-08 on the M4 Pro (24 GB, 12 cores), macOS 27, following `research/linux-gpu.md` section 5. Folder `S=/Users/kratos/hehe/tug-gpu-spike`, outputs in `$S/out`, the VM folder in `$S/vm`. Steps 3 and later were not started.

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
