# GPU graphics for Linux guests on Tug: research and spike plan

Written 2026-12-06 on the M4 Pro (24 GB, 12 cores), macOS 27.0.1. Nothing was built and no VM was started. Sources were cloned into `/Users/kratos/hehe/tug-gpu-research/` and read. Every fact this file leans on is in section 7 with how it was checked. "Pin" means libkrun `c4d283c2` (v1.19.8), the commit Tug builds. "Main" means libkrun `7244f044` (2026-12-03).

## 1. The answer in plain words

Yes. A Linux guest can draw on the Mac's GPU under Tug, for a full desktop in a Mac window and for single app windows. The route is libkrun with Venus (Vulkan sent from the guest to the Mac) on top of KosmicKrisp (Mesa's Vulkan driver for Metal), with Zink in the guest for OpenGL. This is what steamac ships daily to a few thousand users, on the same libkrun commit Tug pins. All of its libkrun patches except one apply on top of Tug's 21 patches without a conflict.

What you get:
- Vulkan 1.4 in the guest and OpenGL 4.6 through Zink. Both, not only OpenGL.
- A desktop compositor (GNOME, KDE) that draws on the GPU, and apps and games that do.
- Sound, live resize, Retina, 120 Hz and pause in memory are all solved by existing patches.

The limits:
- **macOS 26 or later** for KosmicKrisp. Tug's floor is already 26. MoltenVK is the fallback and Khronos deprecated it on 2026-11-25.
- **Guest images.** The guest needs Linux 7.2 or newer and Mesa 26.2.4 or newer. Both carry the fix for 4K guest pages on a 16K host. Today that means Fedora 44, Ubuntu 26.10 and Arch. Ubuntu 26.04 has the Mesa but a 7.0 kernel. Debian 13 and Fedora 43 have neither. Those run on software rendering or on Tug's own kernel.
- **A settings step in the guest.** The desktop must be told to use Zink. That is one environment file, not a patched Mesa. So acceleration starts after a small guest tools install, not inside the installer.
- **No suspend to disk.** The Mac's GPU state cannot be saved. Closing the window can pause the VM in memory or shut it down.
- **No Rosetta.** x86 programs use FEX.
- **No boot menu on screen** unless Tug shows the firmware's text console itself. Installer ISOs are unproven on this route. Ready disk images are the safe first step.
- **No USB passthrough and no camera.**

Confidence:
- An accelerated desktop on a guest image that Tug prepares (a stock Fedora 44 with a small Tug settings package): about 85 percent. steamac proves each layer, but with its own guest.
- The same on a user's own stock install of Fedora 44 or Ubuntu 26.10 with only the settings package: about 60 percent. Nobody has shown it. The parts are all upstream now, which was not true three months ago.
- That upstream virglrenderer and upstream KosmicKrisp are enough without steamac's forks: about 50 percent. If not, steamac's patches for both are MIT and can be taken.
- That the desktop feels smooth at Retina size: unknown. No project publishes a desktop frame rate for this path. Only the spike can say.

## 2. The routes compared

| | A. libkrun + Venus (steamac style) | B. Apple framework + own virtio-gpu (ezvm, RiftVM) | C. Apple framework, software rendering (approved phase 1) |
|---|---|---|---|
| Proven by | steamac: SteamOS, Plasma, games, on Tug's exact libkrun commit. UTM 5 ships Venus on QEMU for stock guests. Podman ships Venus for compute. | ezvm and RiftVM. They are one codebase by one author, 116 and 22 stars. One guest (Omarchy). | Apple's sample, UTM, Parallels, every VM app |
| Guest API | Vulkan 1.4, OpenGL 4.6 through Zink | OpenGL ES 3.0 and desktop OpenGL 2.1 only (ANGLE on Metal). No Vulkan. | llvmpipe: OpenGL 4.5 on the CPU, lavapipe Vulkan |
| Measured speed | Games at 60 to 120 fps (steamac). Compute at 75 to 80 percent of native (Red Hat). No desktop numbers. | glmark2 at 1280x720: 495 to 1556 against 269 to 296 on llvmpipe. Desktop at about 60 fps at 1920x1080. | No numbers for this Mac yet. Phase 0 item 1 measures it. |
| Stock distros | Kernel 7.2+ and Mesa 26.2.4+: Fedora 44, Ubuntu 26.10, Arch. Plus one settings file. | Any distro with the virgl driver, which is all of them. No kernel floor. | Any |
| macOS floor | 26 (KosmicKrisp). 15 with MoltenVK. | 27 | 13 |
| Display, resize, HiDPI | Tug writes a Metal view. Patches give blob scanouts and live resize. | Tug writes the device and the view | Free (`VZVirtualMachineView`) |
| Keyboard, pointer | Tug writes virtio-input devices from `NSEvent` | Apple's USB devices work. A custom virtio-input device does not (no config writes in the API). | Free |
| Hardware cursor | Missing. Stock panics, steamac drops the image. Tug writes a small patch. | Tug writes it | Free |
| Sound out and in | steamac's CoreAudio patches (about 6k patch lines) | Free (Apple's virtio sound) | Free |
| Clipboard | Tug writes it (SPICE agent protocol or own agent) | Free (SPICE port) | Free |
| EFI and installer ISO | Firmware file from krunkit. No screen output before the kernel. ISO boot unproven. | Free | Free |
| Shared folders | Tug's own virtio-fs, same `/Users` path and rules as containers | Apple's virtio-fs | Apple's virtio-fs |
| x86 programs | FEX | Rosetta | Rosetta |
| USB passthrough | No | Yes (macOS 27) | Yes (macOS 27) |
| Suspend to disk | No. Pause in memory with a patch. | No. Custom device state is not restorable (RiftVM says so). | Yes |
| Memory while open | Returned through free page reporting | Grows and stays | Grows and stays |
| Code Tug owns | About 4k lines of Swift, 20 taken libkrun patches (about 11k patch lines), 1 to 3 own patches, 3 kernel backports, build recipes for virglrenderer and KosmicKrisp | About 5k lines for the device, plus virglrenderer, libepoxy and an ANGLE build | About 800 lines of Swift |
| Licences | Apache-2.0 (libkrun, steamac patches), MIT (virglrenderer, Mesa, patches for them), GPL-2.0 (kernel patches) | MIT (ezvm), MIT, BSD-3 (ANGLE) | None |
| Main risks | Patch pile on an old pin while upstream rewrites its API. Metal shader compile stutter. A guest GPU fault can end the VM process. Stock distro path unproven. | Months-old Apple API with two small users. OpenGL only and ES 3.0 at that (Ghostty needs 4.3 and fails). Small speedup. | Slow full-screen animation at Retina |

Two notes on the table.

Route B's speedup is small because llvmpipe on Apple silicon is already fast and ANGLE caps the API at ES 3.0. It keeps Apple's VM but loses suspend to disk anyway. It does not justify its cost.

A fourth shape exists on paper: Apple's VM with a custom virtio-gpu that runs Venus instead of virgl. The API allows it (one shared memory region, host memory can be mapped into it). Nobody has built it. It would keep Rosetta, EFI, USB and Apple's sound, and give Vulkan. It needs macOS 27 and a rewrite of libkrun's GPU device for Apple's queue API. Worth a look only after route A works, as a way to drop the EFI and input work.

## 3. Recommendation

**Use route A for acceleration. Keep the approved plan's order: desktop VM phase 1 stays on Apple's framework with software rendering. The accelerated engine comes second, as its own engine, after a spike. Run that spike early, right after phase 0.**

Evidence for route A:
- It is the only route with Vulkan, and the only one with a large real user base on Tug's own engine and commit.
- I applied steamac's 25 libkrun patches on top of Tug's 21 with `git apply`. 24 apply clean. The one that fails (0024, guest RAM backing) does the same job as Tug's 0015 and is not needed. Only two files are touched by both stacks (`builder.rs`, `vstate.rs`). This was a text check, not a compile.
- The guest side went upstream this autumn. The kernel feature is in Linux 7.2. The Mesa fix is in 26.3.0 and was backported to 26.2.4. Current Fedora, Ubuntu and Arch ship both.
- Upstream virglrenderer merged the macOS Venus memory work between September and November 2026. Upstream KosmicKrisp gained geometry shaders on 2026-10-29, which is the feature UTM names as the reason desktops fail on Vulkan.
- The presentation path is simple and known: the host copies the guest's finished frame out of shared memory into a Metal texture. One copy of 20.7 MB at Retina size, a few milliseconds.

Why phase 1 still stays on Apple's framework:
- It is 20 hours and gives stock ISOs, suspend to disk, Rosetta, sound, clipboard and USB with no patches. The accelerated engine is about 150 hours and gives none of those for free.
- The two engines do not share code that would be thrown away. The `tug vm` commands, the VM store and the window shell are common.
- The accelerated engine cannot replace the first one. It will not run Debian 13, Ubuntu 26.04 or any guest older than this autumn with acceleration, and it cannot suspend to disk.

What the user sees in the end: `tug vm create` makes an Apple framework VM by default. `tug vm create --gpu` (or a setting per VM) makes a libkrun VM for a supported distro. A VM cannot switch engine after creation without care, because the disk boots either way but the guest tools differ.

What is lost on an accelerated VM, said once more: stock installer ISOs (first version uses ready images), suspend to disk, Rosetta, USB, the boot menu on screen, and guests older than kernel 7.2.

What would change this recommendation:
- Phase 0 item 1 shows llvmpipe below 30 fps for normal use at Retina size, and the spike shows a stock Fedora 44 at 60 fps with only the settings package. Then the accelerated engine becomes the default for supported distros and phase 1 shrinks to the fallback.
- The spike fails on both host drivers for desktop compositing. Then acceleration ships for app windows and Vulkan programs only, and desktops stay on software rendering.
- Apple adds 3D to its Linux graphics device. Then route A is only for app windows.
- libkrun upstream merges blob scanouts, a cursor and a macOS sound back end. Then Tug moves off the pin and drops most taken patches. None of this is in main today.

Why stay on the pin and not move to main: main removed the in-tree `rutabaga_gfx` (it is now an external crate) and removed the sound device. steamac's GPU patches edit the in-tree copy and its sound patches edit the removed device. Main still panics on cursor and blob scanout commands. Moving would mean rewriting the patches and porting `Machine.swift` to the new API for no gain.

## 4. Dependency and patch inventory

### 4.1 Host components

| Component | Source and version | Licence | Build on macOS | Size | Notes |
|---|---|---|---|---|---|
| libkrun | `github.com/libkrun/libkrun` `c4d283c233bc0ae1993c289ec2a1b4da2242f1f8` (v1.19.8) | Apache-2.0 | As today, with features `blk,net,gpu,input,snd` | 8.5 MB with GPU (Homebrew build measured). Tug's is smaller today. | One dylib for both engines. GPU, input and sound are off unless configured. |
| virglrenderer | First choice: upstream `gitlab.freedesktop.org/virgl/virglrenderer` main `7b0f9d6ad3a8aca067f086fd9999a37a167d3a6e` (2026-11-30). Fallback: steamac's recipe, UTM fork `5d26f605` merged with upstream `aafa9bd2` plus its 24 patches. | MIT | meson, `-Dvenus=true -Drender-server-mode=thread -Drender-server-worker=thread`. Needs Python with mako and pyyaml. | About 2 MB (estimate) | Latest tag is 1.3.0 from 2026-01-23 and has none of the macOS memory work. Must build from main. |
| KosmicKrisp | Mesa main at or after `14f59d063887011b54b1e4da7785b4d83b4c4347` (2026-10-29, geometry shaders). Suggested pin for the spike: `f8069bb2f043fa6064cd50b2ab6ce8873cde6a7b` (2026-12-03). Fallback: steamac's pin `ce576c29` plus its patches 0016 to 0021 (LINEAR images, host pointer imports). | MIT | Two meson builds: Mesa's shader tools with LLVM first, then the driver with `-Dvulkan-drivers=kosmickrisp -Dllvm=disabled --prefer-static`. Homebrew `llvm`, `spirv-llvm-translator`, `spirv-tools`, `libclc`, `glslang`, `meson`, `ninja` are already on this Mac. | 15 to 30 MB (estimate, not measured) | Needs macOS 26 and Metal 4. Not in Mesa 26.3, which branched before geometry shaders. LunarG's Vulkan SDK also ships a build. |
| MoltenVK (fallback only) | Homebrew `molten-vk` 1.4.2 is on this Mac. steamac uses the UTM fork `05604465` with patches. | Apache-2.0 | Homebrew bottle for the spike | 5.3 MB (measured) | Deprecated by Khronos 2026-11-25. Stock build lacks geometry shader support for desktops (UTM release note). |
| libepoxy | 1.5.10, Homebrew or built from `github.com/anholt/libepoxy` | MIT | meson | 1.2 MB (measured) | Only needed because virglrenderer links it. Upstream has a `vrend` option that may drop it. Not checked. |
| EFI firmware | `edk2/KRUN_EFI.silent.fd` in `github.com/libkrun/krunkit` (`5e227fa`), also at `/opt/homebrew/share/krunkit/` on this Mac | krunkit is Apache-2.0. EDK2 is BSD-2-Clause-Patent. The file's build recipe is not in the repo. | Use the file, or build EDK2 ArmVirt later | 2.0 MB | Loaded with `krun_set_firmware`. Works without the `efi` build feature. Whether it has a display driver could not be read from the compressed file. Assume it has none. |

Bundle: the three dylibs go next to `libkrun.dylib` with `@rpath` install names, ad hoc signed. Never rewrite a dylib in place while a VM runs (steamac installs by rename for this reason).

### 4.2 libkrun patches to take from steamac

All from `github.com/fxgl/steamac` `host/libkrun/patches/` at `671c66b0` (2026-12-05). Its NOTICE says its changes in a patch carry the licence of the patched project, so Apache-2.0. Keep the author line of each patch. Patch 0001 and 0020 are by another author (from libkrun PR 880, closed unmerged, and PR 997).

Text apply on top of Tug 0001 to 0021 was checked for the whole set and for the subset below.

| Patch | What it does | Needs | Take |
|---|---|---|---|
| 0001 Rutabaga2D fallback | 2D resources and global fences when virglrenderer runs Venus only. Without it GNOME on KMS stalls after its first page flip and there is no console. | Nothing | Yes |
| 0002 Venus blobs through shm fds | Maps Venus memory into the guest from the shm fd virglrenderer exports, with `hv_vm_map`. Drops the old `map_ptr` API of the Homebrew fork. Turns on render server and async fence flags. | A virglrenderer that exports `VIRGL_RENDERER_BLOB_FD_TYPE_SHM` (upstream since 2026-10-18, or the UTM fork) | Yes |
| 0003 `SET_SCANOUT_BLOB` and cursor queue | Stops the panic. On flush, copies the blob's rows into the display back end's frame. Drains cursor commands on a thread and drops them. | 0002 | Yes |
| 0004 Venus fences | Asks for `THREAD_SYNC` so fences signal. Without it every Vulkan client hangs. | 0002 | Yes |
| 0005 virglrenderer log by level | Shows why Venus failed at the default log level | Nothing | Yes |
| 0006 console port reopen | Stops a VMM abort when a guest agent reopens a virtio-console port | Nothing | Yes if the clipboard uses a console port |
| 0007 `krun_display_resize` | Live resize: new EDID, display event, guest hotplug | Nothing | Yes |
| 0008 thread QoS | vCPU and GPU worker threads at user-interactive | Nothing | Desktop helper only. Tug must gate it so the shared container VM keeps its QoS. |
| 0009 CoreAudio back end | Makes `snd` build on macOS. Playback, capture, volume, device choice. | Nothing | Yes |
| 0011 pause and resume | `krun_pause`, `krun_resume`, hides the pause from the guest's clock | 0009 (touches the sound file) | Yes |
| 0012 speaker layout routing | Device-bound output unit, instant follow of AirPods or unplug | 0009 | Yes |
| 0015, 0016, 0022 DisplayID | Modes the old EDID cannot describe: 2880x1800 at 120 Hz overflows its pixel clock, and widths above 4095 | 0007 | Yes |
| 0018 playback tap | Streaming hook | 0012 | Only because 0023 does not apply without it |
| 0019, 0021 capture hardening | Microphone start cannot block the sound control queue | 0009, 0012 | Yes |
| 0020 GPU unit tests build | From upstream stable-1.19.x | Nothing | Yes |
| 0023 sound watchdog and warm-up | Creates the output unit during boot. A cold CoreAudio took 2 s and the guest timed out. | 0018 | Yes |
| 0025 test fixtures | Tests build after 0011 | 0011 | Yes |
| 0010 GPU activity counters | Needs steamac's virglrenderer patch 0009 | | No |
| 0013 wmtr | DirectX remoting for games | | No |
| 0014, 0017 diagnostics | Block and net error text | | No |
| 0024 hypervisor-backed RAM | Conflicts with Tug 0015, same purpose | | No |

Overlap with Tug's stack: Tug's patches change fs, vsock, balloon, memory, `mmio.rs`, `bus.rs`, `builder.rs` and `vstate.rs`. steamac's change gpu, snd, display, console, `lib.rs`, `hvf`, `builder.rs` and `vstate.rs`. The two shared files are touched by 0007, 0008, 0011. One thing to check when compiling: Tug's 0001 serves fs requests on the vCPU thread, and 0011 parks vCPU threads on pause. A paused VM must not hold a host file lock. Test pause during heavy file I/O.

### 4.3 Patches Tug writes

1. **Cursor plane (about 250 lines of Rust and header).** On `UPDATE_CURSOR`, read the 64x64 cursor resource and hand image, hotspot and visibility to a new display back end callback. The Swift side sets an `NSCursor`. Without it the guest's cursor image is lost on GNOME and KDE and the Mac arrow never changes shape. The stopgap with no patch is to force software cursors in the guest (`MUTTER_DEBUG_DISABLE_HW_CURSORS=1`, `KWIN_FORCE_SW_CURSOR=1`).
2. **Blob lookup for app windows (about 150 lines).** `krun_gpu_blob_fd(ctx, resource_id)` returns the shm fd, size and layout of a blob resource, so the window host can read a client buffer the guest names. See 6.2.
3. **Driver choice by path (take steamac virglrenderer patch 0013, MIT)** if upstream's `dlopen("libvulkan.dylib")` is awkward to bundle.

### 4.4 Guest kernel

Tug's kernel is 6.18.66 with 4K pages. `VIRTIO_GPU_F_BLOB_ALIGNMENT` support entered Linux in 7.2. Without it a 4K guest hands the 16K host blobs it cannot map.

For Tug's own kernel (app windows, and desktop images that boot Tug's kernel):
- Backport `7b5121c3374e` (support the feature), `47248e0d8264` (honour it), `6bd7e82e2653` (`VIRTGPU_PARAM_BLOB_ALIGNMENT`) from mainline. GPL-2.0.
- Add steamac `guest/kernel/patches/0001` (aligned placement in the host visible region, 38 lines, GPL-2.0).
- Optional, from steamac: 0006 and 0007 (virtio sound xrun fixes). Stock distro kernels do not have them. Check if they went upstream before taking.
- `guest/kernel/gpu.fragment`:
```
CONFIG_DRM=y
CONFIG_DRM_VIRTIO_GPU=y
CONFIG_DRM_VIRTIO_GPU_KMS=y
CONFIG_UDMABUF=y
CONFIG_SYNC_FILE=y
CONFIG_SOUND=y
CONFIG_SND=y
CONFIG_SND_VIRTIO=y
```
`CONFIG_DRM_VIRTIO_GPU_KMS=y` is needed for a desktop scanout. The shared container VM can keep it off. `VIRTIO_INPUT` and `INPUT_EVDEV` are already on.

For stock distro VMs the distro's own kernel boots through EFI and must be 7.2 or newer.

### 4.5 Guest image recipe

First supported image: **Fedora 44 Workstation aarch64** (kernel 7.3.7, Mesa 26.2.8 on 2026-12-06). Fedora publishes a ready raw disk image for aarch64, so no installer is needed.

Recipe, built in a Tug container so it repeats:
1. Download the raw image by URL and SHA-256. Convert nothing: libkrun reads raw.
2. Mount it in a privileged Fedora 44 container (loop device), `dnf install` nothing from outside Fedora.
3. Add package `tug-guest` (a small RPM built in the same container):
   - `/etc/environment.d/50-tug-gpu.conf`: `MESA_LOADER_DRIVER_OVERRIDE=zink`. Add `GSK_RENDERER=ngl` only if the spike shows GTK's Vulkan renderer misbehaves.
   - `/etc/modules-load.d/tug.conf`: `virtio_gpu`, `virtio_input`, `virtio_snd`, `virtiofs`.
   - A dracut config that puts `virtio_gpu` in the initramfs so the boot splash shows.
   - `tug-guest` agent (Go, static): mounts the `mac` share at `/Users/<user>`, sets the clock after resume, registers FEX if asked, carries the clipboard if the SPICE agent path fails.
   - `spice-vdagent` enabled if the clipboard design in 6.1 phase G5 uses it.
4. Stock Mesa. No Mesa patch. steamac's six Mesa patches are: one Zink fix that is upstream in 26.3.0, one Venus fix that is upstream and backported, one tied to its own KosmicKrisp change, and three for gamescope swapchains.
5. Compositor: the distro's own (GNOME on Wayland). Xwayland uses glamor on Zink.

The same package, as a `.deb`, covers Ubuntu 26.10. For a user's own install the package is the only step.

Check in the spike: that Fedora's and Ubuntu's `mesa-vulkan-drivers` for aarch64 include the virtio (Venus) driver and that Zink is in their `libgallium`. Both are believed true and not verified here.

## 5. The spike

Goal: decide route A with numbers. Work in a new folder `/Users/kratos/hehe/tug-gpu-spike/` on a Tug worktree cut from `integration/stable`. Nothing touches the installed Tug or `~/.tug`: the spike runs its own launcher with its own data folder.

Needs from the user before it starts: OK for `brew install dtc lld` (both missing here), about 4 GB of downloads (Mesa source, Fedora image), and a quiet machine (the Mesa build uses all cores for about 10 to 15 minutes).

Shorthand: `S=/Users/kratos/hehe/tug-gpu-spike`, `O=$S/out`, `R=/Users/kratos/hehe/tug-gpu-research`.

**Step 1. Host Vulkan stack, no VM (3 h).**
```
python3 -m venv $S/venv && $S/venv/bin/pip install mako pyyaml packaging
git clone https://gitlab.freedesktop.org/virgl/virglrenderer.git $S/virglrenderer
git -C $S/virglrenderer checkout 7b0f9d6ad3a8aca067f086fd9999a37a167d3a6e
PATH=$S/venv/bin:$PATH meson setup $S/build-virgl $S/virglrenderer --prefix=$O --libdir=lib \
  --buildtype=release -Dvenus=true -Dvulkan-dload=true \
  -Drender-server-mode=thread -Drender-server-worker=thread -Dvideo=false -Dtests=true
ninja -C $S/build-virgl install && meson test -C $S/build-virgl

git clone --filter=blob:none https://gitlab.freedesktop.org/mesa/mesa.git $S/mesa
git -C $S/mesa checkout f8069bb2f043fa6064cd50b2ab6ce8873cde6a7b
```
Then build KosmicKrisp with the two meson invocations in `$R/steamac/host/kosmickrisp/build.sh` lines 610 to 627 (shader tools first, then the driver), without its patches. Copy `libvulkan_kosmickrisp.dylib` to `$O/lib/`. Build and run `$R/steamac/host/virglrenderer/test/venus_check.c` against it: it starts virglrenderer with Venus and creates a context without a VM.
- Pass: virglrenderer's tests pass. `venus_check` reports a Vulkan 1.4 device named for the M4 Pro. Record dylib sizes.
- Fail on virglrenderer: build steamac's recipe instead (`$R/steamac/host/virglrenderer/build.sh` shows the fork, the merge and the 24 patches). Add 3 h.
- Fail on KosmicKrisp: use Homebrew MoltenVK for steps 2 and 3 and report that desktops will likely not work (UTM's note).

**Step 2. Vulkan in the guest, headless (6 h).**
1. Add `guest/kernel/gpu.fragment` and the four kernel patches from 4.4. Build with `guest/kernel/build.sh gpu`.
2. Copy `vendor/libkrun/build.sh` to the spike, add steamac patches 0001 to 0005 and 0020 after Tug's, build with `--features blk,net,gpu` and `PKG_CONFIG_PATH=$O/lib/pkgconfig`. Run `cargo test -p devices --features gpu --lib -- virtio::gpu` (package name as in `src/devices/Cargo.toml`).
3. Write a 150 line launcher (C or Swift) from `$R/steamac/host/libkrun/test/smoke.c`: Tug's kernel and root filesystem, `krun_set_gpu_options2(ctx, (1<<6)|(1<<7), 8ull<<30)` (Venus, no virgl, 8 GiB address window), no display. Sign it with the hypervisor entitlement. Set `DYLD_LIBRARY_PATH=$O/lib` and point virglrenderer at the driver (a `libvulkan.dylib` symlink to the KosmicKrisp dylib in `$O/lib`).
4. In the guest: `docker run --rm --device /dev/dri/renderD128 fedora:44 sh -c 'dnf -y install mesa-vulkan-drivers vulkan-tools vkmark mesa-dri-drivers glmark2 && vulkaninfo --summary && vkmark --winsys headless'`. Repeat `vkmark` with `VK_DRIVER_FILES` set to lavapipe.
- Pass: `vulkaninfo` names `Virtio-GPU Venus (Apple M4 Pro)` with API 1.4. `vkmark` finishes all scenes with no VMM abort and scores at least 5 times lavapipe. With the GPU device configured and unused, the launcher's idle memory and CPU are within 50 MB and 0.2 percent of a run without it.
- Fail (hang on first client): fence problem, check 0004 and the virglrenderer flags. Fail (blob map refused): the kernel backport is wrong, try the 16K kernel variant (`build.sh 16k` plus the fragment) to confirm. Fail on KosmicKrisp only: add steamac's KosmicKrisp patches 0016 to 0021 and retry. If Vulkan cannot be made to work on either driver in the time box, **stop and report**: route A is dead for now.

**Step 3. A scanout in a Mac window, with input and resize (6 h).**
1. Add patches 0007, 0015, 0016, 0022 and feature `input`.
2. Extend the launcher into a small AppKit program: display back end with three CPU frame buffers, upload to an `MTLTexture`, draw into a `CAMetalLayer` (model: `$R/steamac/host/launcher/Sources/steamac-vm/DisplayBackend.swift` and `Renderer.swift`, read for design, write Tug's own). One virtio keyboard and one absolute pointer device from `NSEvent` (model: `InputDevice.swift`).
3. In a container with `--device /dev/dri --privileged`: `kmscube` on Zink (`MESA_LOADER_DRIVER_OVERRIDE=zink`), then `weston --backend=drm` with `weston-simple-egl`.
- Pass: the cube is on screen at 2880x1800 and `kmscube` reports at least 60 fps. A screenshot matches a guest side readback of one known pixel. `evtest` in the guest sees keys and pointer. Dragging the window edge changes the guest mode within 1 s. Host copy plus upload time per full frame is under 4 ms (log it).
- Fail (black scanout): Zink could not render to a LINEAR image on KosmicKrisp. Apply steamac KosmicKrisp 0016 to 0021 and virglrenderer 0001. If still black, try MoltenVK. If Zink cannot scan out on either, desktops are out and only offscreen Vulkan and app windows remain: **stop and report**.

**Step 4. A stock desktop (7 h).**
1. Download the Fedora 44 Workstation aarch64 raw image. Boot it with `krun_set_firmware` (`/opt/homebrew/share/krunkit/KRUN_EFI.silent.fd`), the image as a virtio-blk disk, console to a log file, gvproxy or Tug's network.
2. First boot without Zink: GNOME must reach the login screen on llvmpipe through patch 0001. This proves the 2D path and the cursor behaviour. Write down what the cursor does.
3. Add the environment file from 4.5 and reboot. Check `gnome-shell`'s renderer with `glxinfo -B` and `eglinfo`.
4. Add `snd` and patches 0009, 0011, 0012, 0018, 0019, 0021, 0023, 0025. Run `speaker-test -t sine -l 1` and play a 1080p video with sound in Firefox.
5. Try one installer ISO boot (Fedora netinstall or Ubuntu 26.10 desktop) as a second read-only disk. Only note whether it reaches the installer.
- Pass: the renderer string contains `zink` and `Venus`. The overview animation and a window drag hold 50 fps or more at 2880x1800 (GNOME's frame counter or a 10 s screen recording). Sound plays with no underrun lines. A 30 minute session with Firefox, a terminal and Files has no VMM abort and no device-lost line.
- Fail (falls back to llvmpipe): try `LIBGL_KOPPER_DRI2=1`, `GSK_RENDERER=ngl`, and KDE (Fedora KDE image) before giving up. Fail (firmware does not boot the image): boot the same root with Tug's GPU kernel directly to finish the measurements, and mark EFI as an open item.

**Step 5. Measure and write up (3 h).** In the Fedora VM: `glmark2-wayland` and `vkmark` at 1920x1200 and 2880x1800, on Zink over Venus and on llvmpipe (`LIBGL_ALWAYS_SOFTWARE=1`). SuperTuxKart at 1280x720. A WebGL aquarium in Firefox. Host CPU of the launcher during an idle desktop and during video. Launcher memory after one hour. Compare with the phase 0 item 1 numbers from the Apple framework VM. Write `bench/linux-gpu-spike.md`.

**Step 6, optional. App window buffer handoff (3 h).** In Tug's GPU kernel with no display: a Venus client renders to a dmabuf, a test program imports it into the virtio-gpu device, calls `DRM_IOCTL_VIRTGPU_RESOURCE_INFO` for the resource id and sends it over vsock. The host reads the blob's shm mapping and compares it with a guest side readback.
- Pass: equal pixels, and the host read costs under 2 ms for 1200x800 at scale 2.

**Total: 25 h without step 6, 28 h with it.** Stop points: after step 2 if Vulkan fails on both drivers, after step 3 if nothing can scan out. The gate to build is step 4 passing with the numbers above and step 5 showing at least 3 times llvmpipe on `glmark2` at Retina size.

## 6. After the spike: build phases

Effort is agent-hours of building. Testing adds about a third. Phases G1 to G6 are the accelerated desktop VM. A1 is accelerated app windows.

### 6.1 Accelerated desktop VM

**G1. Engine build (16 h).**
Goal: Tug's build produces a libkrun with GPU, input and sound, plus virglrenderer and KosmicKrisp, bundled and signed.
Deliverables: `vendor/virglrenderer/build.sh`, `vendor/kosmickrisp/build.sh` (pinned commits, patches folder each), `vendor/libkrun/patches/0022` onward (the table in 4.2, renumbered, notices kept), `vendor/libkrun/build.sh` features, `guest/kernel/gpu.fragment` and patches, licence texts in the bundle, the cursor patch from 4.3.
Gate: clean build from scratch. libkrun's GPU and sound unit tests pass. The existing Tug suites (`fresh.sh`, clock tests, bind mount tests) pass with the new dylib and GPU off. Idle `tugd` memory unchanged within 20 MB.
Risk: the KosmicKrisp build needs Homebrew LLVM on the build machine. Fallback: ship the LunarG SDK's dylib.

**G2. Display and input helper (40 h).**
Goal: `Tug VM.app` can host a libkrun VM with a sharp, resizable, 120 Hz window and full keyboard and pointer.
What exists: stock libkrun has a CPU frame callback API and custom input devices at the pin and on main. Main adds a dmabuf display API that is Linux only. steamac's launcher is the working model. Apple's view gives all of this for free on the other engine.
Design:
- Display: back end with three frames per scanout, damage rectangles, `MTLTexture.replace(region:)`, `CAMetalLayer` with `displaySyncEnabled`, sRGB colour space, at most one frame in flight. Guest size is window size times backing scale. EDID physical size from the real screen so the guest picks scale 2 by itself. Refresh rate from the screen (120 on ProMotion) through `krun_display_set_refresh_rate`. Live resize through `krun_display_resize`, throttled to the end of a drag step. Full screen is a normal `NSWindow` full screen.
- Skip: HDR and wide colour (virtio-gpu scanouts are 8 bit BGRA), variable refresh, more than one display (libkrun allows 16, version 1 uses 1).
- Keyboard: one virtio keyboard. macOS virtual key codes to evdev codes, physical keys. The guest's layout decides what they type. The Mac's input sources map to XKB layouts and are sent to the guest tools. Key repeat is the guest's (drop `isARepeat`). Dead keys work in the guest layout. Mac input methods do not work in a full VM on any engine. Cmd maps to Super by default, with a setting for Cmd as Ctrl. Cmd+Tab and Cmd+Q stay with the Mac unless capture is on.
- Pointer: one absolute device (tablet style) for normal use, so the Mac pointer and the guest pointer are the same point and no capture is needed. A second relative mouse device used only while capture is on (`CGAssociateMouseAndMouseCursorPosition(0)`), for games. Scroll: `scrollingDeltaY` to `REL_WHEEL_HI_RES` plus whole notches, momentum events passed through. Pinch and swipe are not sent in version 1.
- Cursor: the Tug cursor patch, shown as an `NSCursor`.
Files: `Sources/tugvm/Krun/` (`KrunMachine.swift`, `DisplayBackend.swift`, `FrameRenderer.swift`, `InputDevice.swift`, `KeyCodes.swift` shared with `tugapp`, `PointerCapture.swift`).
Gate: resize follows within 1 s and stays sharp at 2x. 200 injected keys arrive in order. Scroll in Firefox is smooth with momentum. The cursor changes shape over text. A 120 Hz screen shows 120 presented frames per second in `glxgears` full screen. Host copy and upload under 4 ms per full Retina frame.
Risk: the two-copy present path costs too much at 5K external screens. Fallback: cap guest size at 2880 wide with a "Sharp" toggle, or later back blobs with an `IOSurface`.

**G3. Sound (10 h).**
What exists: virtio-snd is in the pin with a PipeWire back end only. Main removed the in-process sound device. Apple's framework gives sound out and in for free.
Design: take the CoreAudio patches. The stock guest needs nothing: `snd_virtio` is in distro kernels and PipeWire picks it up. Facts from the patch text: formats U8, S16, S32, float, 8 to 48 kHz, 1 or 2 channels by default, 40 ms buffer by default, about 65 ms measured latency on built-in speakers, follows the default output device and reacts at once to AirPods or an unplug, pause aware. Volume and mute keys act on the Mac's output, so they just work. Latency is reported to the guest, which is what keeps video in sync.
Microphone: capture exists in the patch but two steamac issues (53, 61) report silence and the author calls it untested. `Tug VM.app` needs `NSMicrophoneUsageDescription` and the `com.apple.security.device.audio-input` entitlement. Ship playback first, microphone behind a setting until it is proven.
App windows keep the plan's PulseAudio over vsock for now. It needs no kernel sound and no libkrun change. Once G3 is in the tree, moving app windows to virtio-snd (PulseAudio in the VM writing to ALSA) would leave one host sound path. Decide that after both work.
Gate: `speaker-test` clean. A 1 kHz tone found by an output tap. Audio and video within 100 ms by eye on a 1080p clip. Plugging in headphones moves the sound within 1 s. No guest control timeouts in `dmesg` after boot.
Risk: sound glitches after an underrun on stock kernels that lack steamac's two ALSA fixes. Fallback: PulseAudio network sink to a Mac helper, the app windows path.

**G4. Boot, images and devices (30 h).**
What exists: libkrun boots a firmware file at the pin. krunkit boots Fedora and RHEL disk images this way for Podman. There is no display before the kernel's driver loads, no USB, no camera. Disks are raw or qcow2. Apple's framework gives EFI with a boot screen, ISO as USB storage and USB passthrough for free.
Design:
- `tug vm create --gpu --image fedora-44` from a small catalogue of ready images (URL, SHA-256, minimum kernel and Mesa). `--iso` on this engine only after the spike's ISO test passed.
- A text view over the virtio console shows firmware and GRUB output until the first scanout arrives. That gives a usable boot menu without a firmware display driver.
- A check at first boot: if the guest kernel is older than 7.2 or Mesa older than 26.2.4, the VM stays on software rendering and says why.
- Shared folder: Tug's virtio-fs with tag `mac`. Network: Tug's existing gvproxy path.
- x86: FEX, registered by the guest tools on request.
- Guest tools package from 4.5, offered from a second virtio-fs tag.
- Not offered: USB passthrough, camera, Windows guests.
Gate: Fedora 44 and Ubuntu 26.10 images reach an accelerated desktop from `tug vm create --gpu` with no manual step. An old guest falls back with a clear message. `/Users/<user>` is mounted. `kill -9` of the helper leaves a disk that boots.
Risk: the firmware cannot boot some image. Fallback: direct kernel boot with Tug's GPU kernel and the image's root partition.

**G5. Clipboard and drag and drop (12 h).**
What exists: nothing in libkrun. Apple's framework has the SPICE clipboard port. steamac wrote its own agent on a virtio-console port (text 1 MiB, PNG 16 MiB, skips password manager items) and has an open issue that it does not work at the login screen.
Design: serve the SPICE agent clipboard protocol on a virtio-console port named `com.redhat.spice.0`, so a stock guest with `spice-vdagent` works with no Tug agent. Text and PNG both ways, `changeCount` polled only while the window is active, concealed pasteboard items skipped. If the spike or this phase shows `spice-vdagent` is unreliable on GNOME Wayland, the `tug-guest` agent carries the clipboard over vsock instead. Files: copy and paste of files is out. Drag and drop is out. The shared folder is the file path.
Gate: text with non-ASCII and a PNG round trip, both directions, on GNOME and KDE.

**G6. Lifecycle (14 h).**
What exists: no save to disk at the pin or on main. Main has a pause and resume call. A snapshot pull request for HVF (libkrun 762) is open and unmerged, and it could not save GPU state anyway. steamac's 0011 gives pause in memory at the pin. Apple's framework gives save to disk, but not with a custom GPU device.
Design: closing the window asks once: pause (memory stays, zero CPU) or shut down. Default shut down after 30 minutes paused, with a setting. The guest's monotonic clock does not see a pause. The wall clock is set by the guest tools on resume and after the Mac wakes. On Mac sleep the VM is left running: vCPU threads stop with the host and the tools fix the clock on wake. Memory: free page reporting returns guest pages while the VM runs, which Apple's engine cannot do. GPU memory is outside guest RAM and is bounded by a budget passed to virglrenderer (steamac patch 0016 does this, take it if upstream lacks a limit).
Gate: pause for 10 minutes and resume with sound and display intact and no watchdog lines in the guest. Mac sleep for 10 minutes and wake: the VM runs and the clock is right within 5 s. After closing all apps in the guest, helper memory falls back within 500 MB of the idle desktop figure.
Risk: memory held by Metal after long sessions (steamac issue 111 reports 16 to 27 GB kept after exit on one setup with its DirectX path). Watch the helper's footprint in the soak test.

Desktop total: about 122 h after the spike.

### 6.2 Accelerated app windows

**A1. GPU buffers in the app window path (40 h, after plan phases 3 and 5).**
Goal: a Vulkan or OpenGL app in a machine or container renders on the Mac's GPU and its window shows the frame with one copy on the host and none in the guest.
Design, which keeps the approved guest compositor:
- The shared VM runs the GPU kernel and has the virtio-gpu device with Venus, no display. `tug-runc` adds `/dev/dri/renderD128` to GUI containers and machines when `"gpu": true`.
- The app's own Mesa does the work. It must be 26.2.4 or newer for Venus, because Tug's kernel has 4K pages. Older images keep software rendering. Apps get `MESA_LOADER_DRIVER_OVERRIDE=zink` from the session environment.
- `tug-compositor` adds `linux-dmabuf-v1` with the LINEAR modifier only. It never renders. For each committed dmabuf it imports the fd into the virtio-gpu device, asks `DRM_IOCTL_VIRTGPU_RESOURCE_INFO` for the resource id, waits for the buffer's fence (`DMA_BUF_IOCTL_EXPORT_SYNC_FILE`), and sends id, size, stride, format and damage in the frame message.
- On the Mac every exportable Venus allocation is shared memory that the host already maps (this is what steamac's scanout copy relies on). `tugd` gets the shm fd for that resource id through the small libkrun patch in 4.3 and passes it to the `tugapp` host over its unix socket. The host maps it once per buffer and copies damaged rows into the window's `IOSurface`.
- So the answer to "can the guest compositor hand a GPU buffer to the Mac without a readback" is yes: there is no GPU readback at all, because the pixels already live in host memory. There is one CPU copy on the host.
- wayvian's way (a Mac-side compositor over the cross-domain channel, Metal texture blit into an `IOSurface`) stays rejected: it needs forks of libkrun and virglrenderer for a Metal texture handle that upstream does not have, and it moves Wayland handling to the Mac.
- Later, true zero copy: back the blob with an `IOSurface` through KosmicKrisp's `VK_EXT_external_memory_metal`. Not needed for 60 fps.
Gate: `glmark2-wayland` and `vkcube` in a container at 5 times the software figure. A WebGL demo in Firefox at 60 fps. SuperTuxKart at 1280x720 at 30 fps or more. All phase 3 gate items pass with `"gpu": true`, and nothing changes with `"gpu": false`. Idle VM memory and CPU unchanged with the device present and unused.
Risk: a buffer the host reads while the app still draws (tearing) if a client skips fences. Fallback: the compositor maps the dmabuf and copies in the guest into the phase 5 shared memory, which is still not a GPU readback.

## 7. Verified facts, assumptions, and corrections

### 7.1 Verified (all on 2026-12-06)

| Fact | Source | How verified |
|---|---|---|
| libkrun at the pin and on main panics on `UpdateCursor`, `MoveCursor` and `SetScanoutBlob` | `src/devices/src/virtio/gpu/worker.rs` at `c4d283c2` lines 195, 198, 339 and at `7244f044` lines 194, 197, 338 | `git show` and `grep` on both |
| The pin's display API is CPU frames only (`alloc_frame`, `present_frame` with damage). Main adds a dmabuf consumer API. | `src/display/libkrun_display.h` at both commits | Read |
| The pin's sound device has only a PipeWire back end. Main has no sound device and no `snd` or `efi` feature. | `git ls-tree`, `src/libkrun/Cargo.toml` at both | Read |
| Main is 631 commits ahead, has `krun_vmm_handle_pause` and `resume`, no snapshot, and removed the in-tree `rutabaga_gfx` (commit `9008901`) | `git rev-list --count`, `include/libkrun.h`, `git log` | Read |
| `krun_set_firmware` works at the pin without the `efi` feature | `src/libkrun/src/lib.rs` line 2310, `src/vmm/src/builder.rs` line 1507 | Read |
| libkrun passes no GL context callbacks to virglrenderer, so virgl (OpenGL) cannot run on macOS without a patch | `src/rutabaga_gfx/src/virgl_renderer.rs` at the pin, `create_gl_context: None` | Read |
| steamac has 25 libkrun patches for `c4d283c2`. 24 apply on top of Tug's 0001 to 0021. 0024 conflicts in `builder.rs` and `vstate.rs`. The 20 patch subset in 4.2 applies. 0023 needs 0018. | `/Users/kratos/hehe/tug-gpu-research/libkrun` | Applied Tug's stack, committed, ran `git apply` per patch. Text only, not compiled. |
| What each steamac patch does | The 25 patch files | Read every commit message in full and the bodies of 0001 to 0004. Bodies of the sound patches were not read line by line. |
| steamac presents a frame by copying rows from the blob's shm mapping into a CPU buffer, then `MTLTexture.replace(region:)` into a `CAMetalLayer` with display sync | Patch 0003, `DisplayBackend.swift`, `Renderer.swift`, `Presenter.swift` | Read |
| steamac drains and drops cursor commands. The guest cursor image is not shown through the cursor plane. | Patch 0003 text and `spawn_cursor_drain` | Read |
| steamac uses a forked virglrenderer (UTM `5d26f605` merged with upstream `aafa9bd2`, 24 patches), KosmicKrisp at Mesa `ce576c29` with about 105 patches, a MoltenVK fork, guest Mesa `4cf09890` with 6 patches, guest kernel 7.2.9 with 8 patches | Its `build.sh` files, `versions.env`, patch folders | Read |
| steamac licences: Apache-2.0 for its code and libkrun patches, MIT for virglrenderer and Mesa patches, GPL-2.0 for kernel patches | `NOTICE`, `LICENSE` | Read |
| steamac: 3567 stars, 68 open issues, created 2026-10-04, release 1.10.1 on 2026-12-05. Open issues are mostly single games. System ones: clipboard not working (140), blurry default scaling (139), microphone silent (53, 61), memory not returned after long DirectX sessions (111), a host out-of-memory reboot during shader compiles on 48 GB (50). | GitHub API | Fetched, read five issue bodies |
| steamac's own figures: `glxgears` about 60 fps through Zink, sound latency about 65 ms, new pipelines stutter 50 to 100 ms once, a DX11 game at 60 fps at 1280x800 on M4 Max | `manual/status.md` | Read. No desktop compositing or `glmark2` numbers exist in the repo. |
| steamac pause is in memory only and cannot be saved to disk | `manual/suspend-and-sleep.md`, patch 0011 | Read |
| Linux gained `VIRTIO_GPU_F_BLOB_ALIGNMENT` in commits `7b5121c3374e`, `47248e0d8264`, `6bd7e82e2653` (2026-05-20), contained in v7.2 | `github.com/torvalds/linux` API | Fetched commits and a compare against v7.2 |
| Mesa `4cf0989083` "venus: honor the virtio-gpu blob alignment" (2026-09-28) is in 26.3.0 and was backported to 26.2.4 (not in 26.2.3) | Mesa mirror `github.com/chaotic-cx/mesa-mirror` | Commit lists per tag. Mesa's own GitLab blocks automated reads. |
| Distro versions: Fedora 44 kernel 7.3.7, Mesa 26.2.8. Fedora 43 Mesa 25.3.6. Ubuntu 26.04 kernel 7.0.0, Mesa 26.2.4 in updates. Ubuntu 26.10 kernel 7.3.0, Mesa 26.2.4. Debian 13 backports have Mesa 26.1.6 and kernel 7.3.4 (its base versions were not in the query result, believed Mesa 25.0 and kernel 6.12). Arch kernel 7.3.7, Mesa 26.3.1. | Fedora mdapi and Bodhi, Launchpad API, sources.debian.org, archlinux.org | Queried. Arch figures are for the x86 repository. |
| Upstream virglrenderer main (`7b0f9d6`, 2026-11-30) has macOS Venus work merged through November: shm export and import (`b503e83`), host memory import (`ec7b7cd`), eventfd emulation (`8f6c5ee`). Latest tag 1.3.0 is dated 2026-01-23. It loads `libvulkan.dylib`, then `libMoltenVK.dylib`. | Clone of upstream | `git log --grep`, read `vkr_library.c` and `meson_options.txt` |
| The UTM fork is 107 commits ahead of upstream and adds a Metal texture handle for the OpenGL path only | Clone of `utmapp/virglrenderer` `macos-next` | `git log`, `grep` |
| Khronos deprecated MoltenVK. KosmicKrisp passed Vulkan 1.4 conformance in September 2026, needs Apple silicon and macOS 26, and is in the Vulkan SDK. | Khronos blog of 2026-11-25 | Fetched and read |
| KosmicKrisp on Mesa main has `VK_EXT_external_memory_host`, `VK_EXT_external_memory_metal` and `geometryShader` (since 2026-10-29) | `kk_physical_device.c` and commit list on the mirror | Read |
| UTM 5.0.9-2 (2026-11-18) ships Vulkan 1.3 through Venus and OpenGL 4.1 through an Apple OpenGL back end, and says Linux desktop rendering in Vulkan does not work for lack of geometry shader indirect draws | UTM release notes | GitHub API |
| The framework's custom virtio device on macOS 27: at most 1 shared memory region, host memory can be mapped into it, save and restore is opt in per device, and the delegate has no callback for guest writes to device configuration | SDK headers `VZCustomVirtioDevice*.h`, `VZVirtioSharedMemoryRegion.h` | Read. Ran a 10 line Swift probe: `maximumAllowedSharedMemoryRegionCount` is 1. |
| ezvm and RiftVM are the same codebase by one author. Graphics are virglrenderer on libepoxy and ANGLE. The guest gets OpenGL ES 3.0 and desktop GL 2.1. Saved state is not restorable with the custom device. | Both repos, `THIRD_PARTY_NOTICES.md`, `CUSTOM_VIRGL_ARCHITECTURE.md`, `RELEASES.md` | Read |
| RiftVM `glmark2` at 1280x720: 495 to 503 and later 1517 to 1556, against 269 to 296 on Apple's device with llvmpipe | `docs/validation/omarchy-custom-virgl-2026-09-13/`, `RELEASES.md` | Read raw result files |
| wayvian: 1 commit in the shallow clone (2026-09-11), forks of libkrun, virglrenderer and libepoxy as submodules, one guest Mesa patch (force 16K alignment). Venus buffers come out as a Metal texture and are blitted into an `IOSurface` sent by Mach port. SHM buffers are copied. | `README.md`, `.gitmodules`, `wayvian/src/wayland/proxy/app.rs` | Read |
| This Mac has Homebrew libkrun 1.19.8 (links MoltenVK and libepoxy), MoltenVK 1.4.2, krunkit 1.3.2 with the firmware file, and the tools to build KosmicKrisp except `dtc` and `lld` (needed by libkrun's make, not by Tug's cargo build) | `brew list --versions`, `otool -L` | Ran |
| The Homebrew formula builds libkrun with `GPU=1` against a virglrenderer fork (`0.10.4e-krunkit`) and MoltenVK. krunkit hardcodes Venus with no virgl and no display. | `homebrew-krun` formulas, `krunkit/src/context.rs` | Read |
| Tug's kernel is 6.18.66 with 4K pages by default. A 16K variant exists. | `guest/kernel/build.sh`, `config-arm64`, `16k.fragment` | Read |

### 7.2 Not verified

| Assumption | Why it matters | Settled in |
|---|---|---|
| Upstream virglrenderer main works with steamac's libkrun patch 0002 without the UTM fork | Size of the fork Tug carries | Spike step 1 and 2 |
| Upstream KosmicKrisp can render to the LINEAR images a scanout needs without steamac's patches 0016 to 0021 | Same | Spike step 3 |
| Zink over Venus runs GNOME Shell, GTK4 and Xwayland glamor correctly on KosmicKrisp | The whole desktop case | Spike step 4 |
| Mesa picks Zink for the virtio-gpu device with only `MESA_LOADER_DRIVER_OVERRIDE=zink` | The "one settings file" claim | Spike step 4 |
| Fedora's and Ubuntu's aarch64 Mesa packages include the Venus driver and Zink | Stock distro support | Spike step 2 and 4 |
| Kernel 7.2 and later always place blobs at aligned offsets without steamac's kernel patch 0001 | Stock kernels | Spike step 4 (watch for refused blob maps in the log) |
| The krunkit firmware boots a Fedora Workstation image and an installer ISO, and has no display driver | Boot design | Spike step 4 |
| Fedora publishes a ready Workstation raw disk image for aarch64 for release 44 (it has for earlier releases) | Image recipe without an installer | Spike step 4. Otherwise install once on the Apple framework engine and reuse the disk. |
| `spice-vdagent` works on GNOME Wayland for the clipboard | Clipboard design | Phase G5. Also open in the approved plan. |
| The taken patches compile together with Tug's stack and pause is safe with fs requests on the vCPU thread | G1 | Spike step 2 (compile), G6 (pause under file load) |
| Desktop frame rates at Retina size | Everything | Spike step 5 |
| KosmicKrisp dylib size, virglrenderer dylib size, build times | Bundle size | Spike step 1 |
| The CoreAudio patch's microphone path works | Microphone | G3 |
| The stock distro kernels' virtio sound driver is free of the xrun bugs steamac patched | Sound quality on stock guests | Spike step 4 |

### 7.3 What `research/linux-gui.md` has wrong or stale

1. "wayvian and steamac both needed a patched guest Mesa. Podman's compute path needs one too." Stale. The fix went into Mesa on 2026-09-28 and is in 26.2.4 and 26.3.0. The kernel half is in Linux 7.2. Stock Fedora 44, Ubuntu 26.10 and Arch carry both.
2. It says 1.19.8 offers `VIRTIO_GPU_F_BLOB_ALIGNMENT` and treats the page size problem as handled. It is handled only if the guest kernel is 7.2 or newer. Tug's 6.18.66 is not.
3. "Within weeks two projects built a Linux 3D virtio-gpu" on the custom device API. ezvm and RiftVM are one codebase by one author.
4. It does not say the custom device route gives only OpenGL ES 3.0 and GL 2.1, has a measured speedup of about 2 to 5 times in `glmark2`, and cannot restore saved state.
5. "The newest tag is still 1.3.0 from February." The tag commit is dated 2026-01-23. The point stands and is stronger: upstream main now also has shm export and eventfd emulation for macOS, so a fork may not be needed.
6. It lists steamac patch 0003 as closing the cursor gap. It only stops the hang. The cursor image is dropped.
7. It asks whether the steamac patches can be taken one at a time. Answered: yes, see 4.2. Patch 0002 is not tied to steamac's fork as such, it needs any virglrenderer that exports shm fds.
8. KosmicKrisp "Vulkan 1.4 conformant" is right, but the Mesa 26.3 release has no geometry shaders in it. A desktop needs a build from Mesa main after 2026-10-29.
9. The approved plan's phase 6 spike says to use "what is already on the Mac (the Homebrew libkrun 1.19.8)". That build uses the old `map_ptr` virglrenderer fork and stock MoltenVK, panics on blob scanouts, and cannot show a desktop. It is fine for a first `vulkaninfo` and nothing more. The plan's `gpu.fragment` also has `DRM_VIRTIO_GPU_KMS=n`, which is right for app windows and wrong for a desktop.
