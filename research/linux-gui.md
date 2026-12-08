# Linux GUI on Tug: research for two future features

Written 2026-12-06 from web pages, GitHub repos, the macOS 27.0 SDK headers on this Mac, and the pinned libkrun source. Nothing was built or run, so every "works" below means "someone else shows it working", not "tested here". Things I could not confirm are marked **unverified**. Web search was a US-only tool with some blocked sites (freedesktop gitlab pages behind Anubis, Medium, Phoronix), so a few facts come from search snippets only and are marked.

The two features:

1. Full Linux VMs with a display (desktop in a Mac window).
2. WSLg style: one Linux GUI app from a container or machine appears as its own Mac window.

## Short answer

- Both features already exist on macOS in other people's projects, and the closest one is built on the exact libkrun commit Tug pins.
- Feature 1 has three real routes: Apple Virtualization.framework (no 3D, easy), libkrun with a display backend and Venus (3D, needs patches), or Virtualization.framework plus a custom virtio-gpu on macOS 27 (3D, brand new API).
- Feature 2 has two real routes: a Wayland proxy over vsock with a Mac compositor (software rendering, proven), or libkrun virtio-gpu cross-domain with a Mac compositor (GPU, alpha).
- Stock libkrun v1.19.8 on macOS is not enough for either. It has no CoreAudio sound, panics on blob scanouts, has no live resize and ships no Mac display backend. A 25-patch set that fixes most of this already exists and targets the same commit as Tug (section A).

---

## A. libkrun graphics today

Tug pins libkrun commit `c4d283c233bc0ae1993c289ec2a1b4da2242f1f8` in `vendor/libkrun/build.sh`. That commit is the tag `v1.19.8` ([tag](https://github.com/libkrun/libkrun/releases/tag/v1.19.8), published 2026-11-06). The repo moved to github.com/libkrun/libkrun (containers/libkrun redirects). Licence is Apache-2.0 ([repo](https://github.com/libkrun/libkrun)). Tug builds it with `--features blk,net` only, so no GPU, input or sound code is compiled today.

Two lines of code exist. `stable-1.19.x` is what Tug uses and still gets fixes (for example "[1.19.x] virtio/gpu: put modes too large..." in [PR 1024](https://github.com/libkrun/libkrun/pull/1024)). `main` is version `2.0.0-dev` with a new builder style C API, `krun_gpu_device_*`, `krun_display_backend_*` and gfxstream ([Cargo.toml on main](https://github.com/libkrun/libkrun/blob/main/src/libkrun/Cargo.toml), [PR 1053](https://github.com/libkrun/libkrun/pull/1053) merged 2026-12-04). The 2.0 API is not what Tug links against. Everything below is the pinned 1.19.8 unless I say "main".

### What the pinned header offers

From [libkrun.h at the pinned commit](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/include/libkrun.h):

| Call | What it does |
|---|---|
| `krun_set_gpu_options2(ctx, virgl_flags, shm_size)` | Turns on virtio-gpu. Flags are virglrenderer flags (`VIRGLRENDERER_VENUS`, `_NO_VIRGL`, `_USE_EGL`, `_RENDER_SERVER`, `_DRM` ...). |
| `krun_add_display`, `krun_display_set_edid/dpi/physical_size/refresh_rate` | Declares up to 16 scanouts (`KRUN_MAX_DISPLAYS`) and the EDID the guest sees. |
| `krun_set_display_backend(ctx, vtable, size)` | The host side of a scanout. See `libkrun_display.h` below. |
| `krun_add_input_device(ctx, config_vtable, ..., events_vtable, ...)` | virtio-input with callbacks you supply. Works on any host. |
| `krun_add_input_device_fd(ctx, fd)` | virtio-input from a `/dev/input/event*` fd. Linux host only, useless on macOS. |
| `krun_set_snd_device(ctx, enable)` | virtio-snd. |
| `krun_set_firmware`, `krun_set_kernel` (RAW, ELF, PE_GZ, IMAGE_BZ2/GZ/ZSTD) | EFI firmware boot or direct kernel boot. |
| `krun_set_nested_virt`, `krun_set_reset_exit_code`, `krun_has_feature` | Nested virt, reboot detection, build feature probe. |

The display interface in [libkrun_display.h](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/include/libkrun_display.h) is one feature, `KRUN_DISPLAY_FEATURE_BASIC_FRAMEBUFFER`. The host implements four callbacks: `configure_scanout(id, width, height, format)`, `disable_scanout`, `alloc_frame` (host hands libkrun a writable buffer) and `present_frame(damage rect)`. There is no cursor callback and no texture or IOSurface handoff. libkrun copies the guest's pixels into the host buffer, so a stock display backend is a CPU copy. Pixel formats are the 32 bit virtio-gpu ones (B8G8R8X8, A8R8G8B8, X8R8G8B8, R8G8B8A8 and so on).

[libkrun_input.h](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/include/libkrun_input.h) lets the host supply the device config (name, ids, event capability bitmaps, abs ranges) and a queue of `krun_input_event` (evdev style type, code, value). So keyboard, mouse and tablet devices are possible on macOS by translating NSEvents to evdev codes yourself.

### Renderers, build features and dependencies on macOS

- Feature flags in the [Makefile](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/Makefile): `GPU=1`, `SND=1`, `INPUT=1`, `EFI=1`, `BLK=1`, `NET=1`, `VIRGL_RESOURCE_MAP2=1`. The [README](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/README.md) lists "virtio-gpu (venus and native-context)" and "virtio-snd" as device support, and says GPU needs virglrenderer-devel.
- The Homebrew tap builds `make BLK=1 NET=1 GPU=1 TIMESYNC=1` and depends on `libepoxy`, `libkrunfw` and a forked `virglrenderer-krun` 0.10.4e, which itself depends on `molten-vk` and is built `-Dvenus=true` ([libkrun.rb](https://github.com/libkrun/homebrew-krun/blob/main/Formula/libkrun.rb), [virglrenderer-krun.rb](https://github.com/libkrun/homebrew-krun/blob/main/Formula/virglrenderer-krun.rb)).
- Renderers: Venus (Vulkan) over MoltenVK is the macOS path that works. Native context (`VIRGLRENDERER_DRM`) is Linux and needs a real host DRM driver (freedreno, amdgpu, asahi), so it does not exist on macOS ([muvm README](https://github.com/AsahiLinux/muvm/blob/main/README.md)). Plain virgl (OpenGL) needs a host GL via EGL, which macOS does not give libkrun; no macOS use of it was found. gfxstream is being added: main has it ([PR 1053](https://github.com/libkrun/libkrun/pull/1053)), a macOS blob mapping fix is still open ([PR 740](https://github.com/libkrun/libkrun/pull/740)), and another user reports running Android 17 on it ([PR 844](https://github.com/libkrun/libkrun/pull/844)). That is as far as I could verify.
- Upstream virglrenderer is gaining macOS Venus support: merged MRs include [1602 (Metal shared memory)](https://gitlab.freedesktop.org/virgl/virglrenderer/-/merge_requests/1602), [1621 (MoltenVK via loader)](https://gitlab.freedesktop.org/virgl/virglrenderer/-/merge_requests/1621), [1685 (import shm as host memory)](https://gitlab.freedesktop.org/virgl/virglrenderer/-/merge_requests/1685), [1705](https://gitlab.freedesktop.org/virgl/virglrenderer/-/merge_requests/1705) and [1727 (eventfd emulation on macOS)](https://gitlab.freedesktop.org/virgl/virglrenderer/-/merge_requests/1727). The newest tag I saw is [1.3.0 from 2026-02-10](https://gitlab.freedesktop.org/virgl/virglrenderer/-/tags), so this work is on main and not in a release. A libkrun issue reports that libkrun main already needs virglrenderer 1.3.0 or newer on macOS ([issue 911](https://github.com/libkrun/libkrun/issues/911)). In the Dec 2026 thread on KosmicKrisp, the maintainer says "libkrun 2.0 uses upstream virglrenderer, and this one can use either MoltenVK or KosmicKrisp" ([issue 387](https://github.com/libkrun/libkrun/issues/387)).
- The guest page size problem is handled: 1.19.8 offers `VIRTIO_GPU_F_BLOB_ALIGNMENT` (16K host pages) ([steamac architecture](https://github.com/fxgl/steamac/blob/main/manual/architecture.md)).

### What actually works on macOS in stock 1.19.8

Read from [worker.rs](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/src/devices/src/virtio/gpu/worker.rs) and the patches below:

- `SetScanoutBlob`, `UpdateCursor` and `MoveCursor` end in `panic!("... unimplemented")`. The guest KMS driver sends `SET_SCANOUT_BLOB` for every blob framebuffer, so a desktop that uses it takes the VMM down. This is the 1.19.8 source; I did not run it.
- With `VIRGLRENDERER_NO_VIRGL` (Venus only, which krunkit sets) 2D resources and global fences fail, so GNOME on KMS stalls after the first page flip. A fix was proposed as [PR 880](https://github.com/libkrun/libkrun/pull/880) (closed, not merged) and appears as patch 0001 in the steamac set.
- virtio-snd has one backend, PipeWire, in `audio_backends/pipewire` ([source](https://github.com/libkrun/libkrun/tree/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/src/devices/src/virtio/snd/audio_backends)). On macOS there is no stock audio backend.
- Cross-domain (the virtio-wl successor, used to pass Wayland to the host): libkrun connects to a host socket named `$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY` taken from the VMM's own environment. The X11 and PipeWire channels are `#[cfg(target_os = "linux")]` only ([virtio_gpu.rs](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/src/devices/src/virtio/gpu/virtio_gpu.rs)). So on macOS the only cross-domain channel is Wayland, and a Mac process listening on that path can be the host compositor.
- Example display: [examples/krun_gtk_display](https://github.com/libkrun/libkrun/tree/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/examples/krun_gtk_display) (GTK4) with [examples/gui_vm](https://github.com/libkrun/libkrun/tree/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/examples/gui_vm). The GTK code has a note that on macOS GTK must run on the main thread, so macOS was considered, but I found no AppKit or Metal backend in the repo and no test that it runs on macOS (**unverified**).
- No libkrun issue or PR about "macOS display" was found; the display work upstream is all Linux (GTK, vhost-user-gpu DMABUF, [PR 862](https://github.com/libkrun/libkrun/pull/862)).

### krunkit

[krunkit](https://github.com/libkrun/krunkit) (Apache-2.0, v1.3.2 from 2026-07-03, repo pushed 2026-12-03) exposes virtio-blk (raw, qcow2), virtio-net (unixgram, unixstream, gvproxy, vmnet-helper), virtio-vsock, virtio-fs, virtio-serial, `--nested`, `--timesync`, and EFI boot with a bundled `KRUN_EFI.silent.fd` ([usage.md](https://github.com/libkrun/krunkit/blob/main/docs/usage.md), [Makefile](https://github.com/libkrun/krunkit/blob/main/Makefile)).

It parses `virtio-gpu`, `virtio-input` and `virtio-rng` flags but does nothing with them: "virtio-input, virtio-gpu, and virtio-rng devices are currently not configured in krun" ([src/virtio.rs](https://github.com/libkrun/krunkit/blob/main/src/virtio.rs)). The GPU is always on, hardcoded as `VIRGLRENDERER_VENUS | VIRGLRENDERER_NO_VIRGL` with no display backend, and a comment calls it "Temporarily enable GPU by default" ([src/context.rs](https://github.com/libkrun/krunkit/blob/main/src/context.rs)). So krunkit gives Vulkan compute, not a display.

Podman uses exactly that. Podman Desktop says the libkrun GPU "only supports vulkan compute shaders, not rendering / draw", needs a patched Mesa from a COPR repo, and the container gets `--device /dev/dri` ([Podman Desktop GPU docs](https://podman-desktop.io/docs/podman/gpu)). Red Hat reports about 75 to 80 percent of native for llama.cpp inference ([Red Hat, 2025-06-05](https://developers.redhat.com/articles/2025/06/05/how-we-improved-ai-inference-macos-podman-containers)). Lima calls its krunkit driver experimental (from a search snippet, **unverified**).

### The existing patch set for Tug's exact commit

[fxgl/steamac](https://github.com/fxgl/steamac) ("FX Steam Launcher", Apache-2.0 for project code, GPL-2.0 for kernel patches, MIT for virglrenderer and Mesa patches, created 2026-10-04, about 3.5k stars, releases almost daily, last push 2026-12-05) runs Valve's SteamOS image in a window on libkrun. Its `host/libkrun/build.sh` says "tag v1.19.8 (c4d283c2)", the same commit as Tug ([build.sh](https://github.com/fxgl/steamac/blob/main/host/libkrun/build.sh)). It builds with `GPU=1 BLK=1 NET=1 INPUT=1 SND=1`. Its 25 patches ([directory](https://github.com/fxgl/steamac/tree/main/host/libkrun/patches)) include:

- 0001 Rutabaga2D fallback for 2D resources when virglrenderer has no GL (from the author of PR 880; it names "a Fedora 44 Workstation guest with GNOME on krunkit/libkrun on macOS").
- 0002 map Venus blobs through virglrenderer shm fds on macOS.
- 0003 implement `SET_SCANOUT_BLOB` and drain the cursor queue (the commit message says the stock code panics).
- 0007 `krun_display_resize(ctx, display, w, h, w_mm, h_mm)`: live resize with a new EDID and a hotplug event to the guest.
- 0009 virtio-snd CoreAudio backend ("PipeWire becomes a Linux-only dependency"), then 0012, 0018, 0019, 0021, 0023 for channels, capture and pacing.
- 0011 `krun_pause` and `krun_resume`, 0008 QoS for vCPU and GPU threads, 0015, 0016, 0022 EDID and DisplayID for large and high refresh modes.

Its host app is Swift/AppKit with a Metal window, optional MetalFX, keyboard, mouse and tablet, guest resolution that follows the window size, EDID built from the screen's physical size ([architecture.md](https://github.com/fxgl/steamac/blob/main/manual/architecture.md)). Sound is "virtio-snd to CoreAudio, latency about 65 ms on built-in speakers" ([status.md](https://github.com/fxgl/steamac/blob/main/manual/status.md)). Clipboard is text and PNG over a virtio-console port named `fx.clipboard` with a guest agent ([clipboard-and-shared-folder.md](https://github.com/fxgl/steamac/blob/main/manual/clipboard-and-shared-folder.md)). It also runs a full KDE Plasma desktop, nested inside gamescope ([desktop-mode.md](https://github.com/fxgl/steamac/blob/main/manual/desktop-mode.md)), and maps the Mac keyboard layout to XKB.

Caution: this is a games launcher with a SteamOS image and a custom Mesa, not a general desktop VM product. Whether Fedora, Ubuntu or Debian stock Mesa works is not shown there (see section G). The patches are separate files, so Tug can take the ones it needs, but the series is large and moves with their release rate.

### Host window apps built on libkrun

- [wayvian](https://codeberg.org/drakulix/wayvian) (MIT for its own parts, alpha, 4 commits, last 2026-09-11): "libkrun-based microVM to proxy linux wayland apps through virtio_gpu to the MacOS desktop". It uses a libkrun fork, virglrenderer fork, Mesa (KosmicKrisp), MoltenVK, ANGLE, Smithay as the host Wayland server, and `wl-cross-domain-proxy` in the guest. By reading `wayvian/src/wayland/proxy/app.rs`: SHM buffers are copied by CPU into an IOSurface, and dmabuf buffers rendered by Venus come out of virglrenderer as a Metal texture (`VIRGL_NATIVE_HANDLE_METAL_TEXTURE`) and are blitted on the GPU into an IOSurface-backed texture, which is sent to the windowing process by mach port. It has a clipboard handler (Wayland data device) and fractional scale. It needs a patched Mesa in the guest. README says "Very much in alpha status at best". Licence of the forks is not stated in what I could read.
- [wl-cross-domain-proxy](https://codeberg.org/drakulix/wl-cross-domain-proxy): a small Rust proxy that replaces sommelier for the guest side, last commit 2026-01-29, licence not stated in what I could read.

### muvm (needs a Linux host)

[muvm](https://github.com/AsahiLinux/muvm) (MIT per its Cargo.toml, 0.7.0 on 2026-10-13, about 1k stars) uses libkrun to run one program in a microVM and shows its windows through the host's display server.

- X11: a guest side X11 bridge forwards X protocol over the cross-domain channel to the host X server, including DRI3 buffers ([guest/bridge/x11.rs](https://github.com/AsahiLinux/muvm/blob/main/crates/muvm/src/guest/bridge/x11.rs)). It uses the host `DISPLAY` and `XAUTHORITY`.
- Audio: a PipeWire bridge over cross-domain ([bridge/pipewire.rs](https://github.com/AsahiLinux/muvm/blob/main/crates/muvm/src/guest/bridge/pipewire.rs)) and 0.7.0 added the `PULSE_SERVER` socket lookup ([release notes](https://github.com/AsahiLinux/muvm/releases/tag/muvm-0.7.0)). 0.7.0 also adds an AT-SPI bridge over vsock.
- Wayland: an old issue still open is "No Wayland support" ([#8](https://github.com/AsahiLinux/muvm/issues/8)). The README now says X11 forwarding via `DISPLAY`.
- GPU: native context only (freedreno, amdgpu, asahi), or `--gpu-mode venus`, which is a muvm option.
- macOS: [issue 164](https://github.com/AsahiLinux/muvm/issues/164) asks; a maintainer answers it is not trivial. muvm is Linux host only today. The bridges use `ptrace`, `process_vm_writev`, `epoll` and memfd, which do not exist on macOS (from the source, **unverified** as a full list).

---

## B. Apple Virtualization.framework for Linux desktops

Checked in the macOS 27.0 SDK headers on this Mac (`/Library/Developer/CommandLineTools/SDKs/MacOSX27.0.sdk/System/Library/Frameworks/Virtualization.framework/Headers`) and Apple's docs.

| Topic | Fact | Source |
|---|---|---|
| Graphics | `VZVirtioGraphicsDeviceConfiguration` (macOS 13). "Maximum of one scanout is supported." Scanout is width and height in pixels. No 3D, no accelerated option, no pixel format choice in the API. A search of every header for "3D", "accelerat" and "IOSurface" finds nothing. | [Apple docs](https://developer.apple.com/documentation/virtualization/vzvirtiographicsdeviceconfiguration), SDK `VZVirtioGraphicsDeviceConfiguration.h` |
| View | `VZVirtualMachineView` (macOS 12) forwards keyboard and mouse. `automaticallyReconfiguresDisplay` (macOS 14) resizes the guest display with the window. `capturesSystemKeys` sends system hot keys to the guest. | SDK `VZVirtualMachineView.h`, [Apple docs](https://developer.apple.com/documentation/virtualization/vzvirtualmachineview) |
| Resize without the view | `VZGraphicsDisplay.reconfigure(sizeInPixels:)` (macOS 14). | SDK `VZGraphicsDisplay.h` |
| Input | `VZUSBKeyboardConfiguration` and `VZUSBScreenCoordinatePointingDeviceConfiguration` (macOS 12). No virtio-input. | SDK headers, [Apple sample](https://developer.apple.com/documentation/virtualization/running-gui-linux-in-a-virtual-machine-on-a-mac) |
| Sound | `VZVirtioSoundDeviceConfiguration` (macOS 12), input and output streams. | SDK header |
| Clipboard | `VZSpiceAgentPortAttachment` (macOS 13) on a virtio console port. Text and images. The guest needs the `spice-vdagent` package. | [Apple sample](https://developer.apple.com/documentation/virtualization/running-gui-linux-in-a-virtual-machine-on-a-mac), [class docs](https://developer.apple.com/documentation/virtualization/vzspiceagentportattachment) |
| Boot | `VZEFIBootLoader` (macOS 13) with a variable store file. The Apple sample installs from an ISO attached as `VZUSBMassStorageDeviceConfiguration`, and names Debian, Fedora and Ubuntu as examples (aarch64 ISOs). | [Apple sample](https://developer.apple.com/documentation/virtualization/running-gui-linux-in-a-virtual-machine-on-a-mac) |
| Secure boot | EFI secure boot enrollment APIs are new in macOS 27 (`VZEFISignature*`, `VZEFIVariableStore` secure boot calls). | SDK headers |
| Rosetta | `VZLinuxRosettaDirectoryShare` (macOS 13), still in the 27 SDK with no deprecation text. Only inside this framework, as Tug's README already says. | SDK `VZLinuxRosettaDirectoryShare.h`, [Tug README](../README.md) |
| Shared folders | `VZVirtioFileSystemDeviceConfiguration` (macOS 12). | SDK header |
| Nested virt | `VZGenericPlatformConfiguration.isNestedVirtualizationSupported` (macOS 15). Needs M3 or newer per [krunkit docs](https://github.com/libkrun/krunkit/blob/main/docs/usage.md) and [Tart FAQ](https://raw.githubusercontent.com/cirruslabs/tart/main/docs/faq.md) (Tart says Linux guests only). | SDK header |
| Balloon | `VZVirtioTraditionalMemoryBalloonDevice` only, set a target size and hope the guest gives pages back. No free page reporting API. Tug's own phase 1 found it did not return memory in 5 of 6 tries ([PLAN.md](../PLAN.md)). | [Apple docs](https://developer.apple.com/documentation/virtualization/vzvirtiotraditionalmemoryballoondevice) |
| Disk | `VZDiskImageStorageDeviceAttachment` takes RAW images ("Only RAW data disk images are supported" in the header). ASIF is a macOS 26 format with a macOS 27 `DiskImageKit` framework; whether the attachment takes ASIF directly is **unverified**. | SDK header, [DiskImageKit](https://developer.apple.com/documentation/diskimagekit) |
| USB | `VZUSBPassthroughDeviceConfiguration` is new in macOS 27 (Accessory Access). | SDK header, [WWDC26 224](https://developer.apple.com/videos/play/wwdc2026/224/) |
| Networking | `VZVmnetNetworkDeviceAttachment` (macOS 26) lets Tug's vmnet design apply to VZ VMs too. | SDK header |

### macOS 27 change that matters: custom virtio devices

macOS 27 adds `VZCustomVirtioDeviceConfiguration` and `VZCustomVirtioDevice` ([class docs](https://developer.apple.com/documentation/virtualization/vzcustomvirtiodeviceconfiguration)). You set `deviceID`, PCI class and subclass, queue count, feature sets, a config space and shared memory regions. The framework calls your delegate when the guest kicks a queue. You walk `VZVirtioQueueElement`s, can map guest memory (`guestMemoryMappingAtPhysicalAddress`) and call `VZVirtioSharedMemoryRegion.mapMemory(atOffset:size:)` to map host memory into the guest. Apple's session shows an entropy device and talks about "custom communication between your host app and your Linux virtual machines" ([WWDC26 session 224](https://developer.apple.com/videos/play/wwdc2026/224/)). It does not mention GPU, sound or clipboard. I found no Apple announcement of 3D for Linux guests. A secondary report of GPU access for macOS guests in 27.3 beta (via private APIs) does not help Linux ([pasqualepillitteri.it](https://pasqualepillitteri.it/en/news/31985/macos-27-3-gpu-neural-engine-virtual-machines), search snippet, **unverified**).

Shared memory regions are exactly what virtio-gpu blob resources need, and others have used this already:

- [ezvm](https://github.com/everettjf/ezvm) (MIT, 116 stars, last push 2026-11-15) implements a virtio-gpu device (device ID 16) on `VZCustomVirtioDevice` that feeds virglrenderer, which runs on libepoxy and ANGLE (EGL/GLES to Metal). The scanout "borrows VirGL's live texture and wraps it in an EGLImage; it does not copy pixels through Swift Data, CGImage, or a CPU readback" ([architecture doc](https://github.com/everettjf/ezvm/blob/main/docs/CUSTOM_VIRGL_ARCHITECTURE.md), last validated 2026-09-01). Dynamic resize is a generation counter plus the virtio-gpu display event.
- The same doc says the macOS 27 beta API "does not expose the guest configuration writes needed by a conforming dynamic virtio-input device", so it uses a USB digitizer plus a vsock guest agent with `uinput`.
- [RiftVM](https://github.com/riftvm/riftvm) (MIT, macOS 27 only, last push 2026-11-18) ships this for one distro (Omarchy, Arch with Hyprland): clipboard and notifications through a guest agent, USB passthrough, shared folders, full screen. Its README says resizing the window scales the desktop and never changes the guest mode.
- UTM has an open request for the same thing, and the maintainer answered "this is something I've been looking into but it'll have to be after Neptune stabilizes" ([UTM issue 7921](https://github.com/utmapp/UTM/issues/7921)).

### What other products do for Linux guests on Apple silicon

| Product | Linux display and 3D | Source |
|---|---|---|
| UTM 5.0.9 | Two engines. QEMU: Vulkan 1.3 through Venus with MoltenVK, OpenGL 4.1 through a CoreGL backend. Release note: "Linux desktop rendering in Vulkan does not work due to lack of support for indirect draws for geometry shaders. Please configure your guest to use the older VirGL Gallium driver." Apple Virtualization engine: no 3D, but USB passthrough, Secure Boot for Linux and snapshots on macOS 27. | [UTM v5.0.9-2](https://github.com/utmapp/UTM/releases/tag/v5.0.9-2) |
| VirtualBuddy | Linux guests via Virtualization.framework (Ubuntu Desktop and Server ARM64 ISOs). No 3D. | [README](https://github.com/insidegui/VirtualBuddy) |
| Tart | Virtualization.framework, Linux images, `--nested` for Linux. Repo now shows as `openai/tart`. Display or headless. | [FAQ](https://raw.githubusercontent.com/cirruslabs/tart/main/docs/faq.md), [repo](https://github.com/openai/tart) |
| Lima | `vz` driver is the default since 1.0. Config has `video.display` with values `vz`, `default`, `none` and `audio.device` `vz`. Not a desktop product. | [vz doc](https://raw.githubusercontent.com/lima-vm/lima/master/website/content/en/docs/config/vmtype/vz.md), [driver source](https://github.com/lima-vm/lima/blob/master/pkg/driver/vz/vz_driver_darwin.go) |
| Parallels | VirGL (virtio-gpu 3D) "enabled in all new virtual machines" for Linux ARM ([KB 128518](https://kb.parallels.com/en/128518)). A forum user says Linux gets OpenGL 4.0 through Mesa/VirGL while the new Metal OpenGL 4.3 driver in version 27 is Windows only ([forum](https://forum.parallels.com/threads/opengl-4-3-new-metal-graphics-engine-support-for-linux-arm-vms.371020/), snippet only). Coherence for Linux needs Parallels Tools and was documented for version 17 ([doc](https://download.parallels.com/desktop/v17/docs/en.lproj/34040.htm)); I could not confirm it works on Apple silicon today (**unverified**). Closed source. |
| VMware Fusion | Fusion 13 release notes: OpenGL 4.3 for Linux arm64 guests on Apple silicon through the Mesa SVGA driver ([13.0 notes](https://docs.vmware.com/en/VMware-Fusion/13.0/rn/vmware-fusion-130-release-notes/index.html), snippet only, **unverified**). Unity mode is removed ([13.6 notes](https://docs.vmware.com/en/VMware-Fusion/13.6/rn/vmware-fusion-136-release-notes/index.html), snippet only). Closed source. |

Takeaway for B: Apple's framework gives a polished window, resize, clipboard, sound, Rosetta and nested virt, with no GPU. Only a custom device (macOS 27) or a non-Apple engine (QEMU, libkrun) gets 3D.

---

## C. OrbStack

OrbStack has no GUI support for Linux machines. Facts:

- Docs: "OrbStack does not currently support running graphical Linux apps by default" and suggests XQuartz or Xrdp ([machines](https://docs.orbstack.dev/machines/)). For containers: "By default, OrbStack doesn't provide an X server or Wayland compositor"; run XQuartz and set `DISPLAY` to `host.docker.internal` over the network ([docker](https://docs.orbstack.dev/docker/)).
- Feature request [issue 3, "Support for GUI apps in Linux machines"](https://github.com/orbstack/orbstack/issues/3): opened 2023-02-20, still open, last comment 2025-11-25 (a user links Apple's VZ GUI sample video). The opening text names XQuartz or Xrdp as the workaround.
- Maintainer on 3D, [issue 199](https://github.com/orbstack/orbstack/issues/199): "3D acceleration is not supported, and may not be feasible unless Apple makes some changes", then "OrbStack machines don't have GPUs at all. WSL works because it supports both Wayland + Xwayland display and 3D acceleration with a custom Mesa driver." He says use Mesa software rendering.
- SSH X11 forwarding was not supported by the built-in SSH server in 2023 ([issue 139](https://github.com/orbstack/orbstack/issues/139), open). In 2026 users still run `ssh -X` from XQuartz, and a 10x slowdown from 2.1.3 to 2.2.0 was fixed in 2.2.4 ([issue 2646](https://github.com/orbstack/orbstack/issues/2646)).
- No official plan or roadmap statement was found. A GUI would therefore be a differentiator against OrbStack, not parity.
- Side note: an OrbStack crash report names `src/hvf/src/aarch64/vcpu.rs` ([issue 2785](https://github.com/orbstack/orbstack/issues/2785)), the same folder layout as libkrun. That suggests a libkrun-derived VMM but it is only an inference.

---

## D. Showing single Linux app windows on the Mac

### X11

| Option | State | Notes |
|---|---|---|
| XQuartz | Alive. Stable [2.8.6 (2026-07-14)](https://www.xquartz.org/releases/XQuartz-2.8.6.html), [2.8.7_rc2 (2026-12-05)](https://www.xquartz.org/releases/XQuartz-2.8.7_rc2.html). 2.8.6 added arm64 slices for glxinfo and glxgears and fixed black X11 surfaces on Apple silicon. Source at [XQuartz/XQuartz](https://github.com/XQuartz/XQuartz) (X11/MIT style, no single licence file shown). Rootless: each X window is a Mac window (long-standing behaviour, **unverified today**). | Direct GL: Apple's GL is OpenGL 2.1 class ([AppleSGLX notes](https://opensource.apple.com/source/X11server/X11server-85/libGL/AppleSGLX-57/RELEASE_NOTES.auto.html), old). Indirect GLX is off by default and needs `defaults write org.macosforge.xquartz.X11 enable_iglx -bool true` ([fdo bug 99146](https://bugs.freedesktop.org/show_bug.cgi?id=99146)). A MacPorts report says indirect GLX is broken on Tahoe 26.5 ([ticket 74003](https://trac.macports.org/ticket/74003)). So GL apps run on software rendering (llvmpipe) in the guest, with X11 pixmap traffic. HiDPI and speed: no reliable current source found (**unverified**). |
| X11 into a container over a socket | XQuartz listens on a launchd unix socket. Bridging the guest's `/tmp/.X11-unix/X0` over vsock to that socket is a standard pattern (from general knowledge, **unverified for Tug**). OrbStack's documented route is TCP to `host.docker.internal` ([docs](https://docs.orbstack.dev/docker/)). | Tug has vsock and a Go guest agent already, so this is the cheapest thing to demo. |
| Xpra | Active: [v7.0.1 on 2026-12-01](https://github.com/Xpra-org/xpra/releases), GPL-2.0. macOS client builds for arm64 are available but "not notarized" ([macOS download page](https://xpra-org.github.io/xpra/Download/MacOS.html)). Seamless windows, video codecs (vp8, vp9, h264 and others), audio and clipboard are Xpra features I know from its docs, not re-verified for the macOS client today. Open macOS issues: [no Dock icon per forwarded app, 1727](https://github.com/Xpra-org/xpra/issues/1727), [blurry windows on a 4K client, 4775](https://github.com/Xpra-org/xpra/issues/4775), [Option key and keymap, 5069](https://github.com/Xpra-org/xpra/issues/5069). | Xpra server runs in the guest (X11 only, Wayland support is partial, **unverified**). GPL means linking its code into Tug is a licence question; running its client as a separate app is not. |

### Wayland

| Option | State | Notes |
|---|---|---|
| [cocoa-way](https://github.com/J-x-Z/cocoa-way) | v2.1.3, last push 2026-11-18, about 1.1k stars, **GPL-3.0**, Rust, Smithay plus Metal. "Rootless maps each xdg-toplevel to a native macOS window, forwarding move, resize, minimize, maximize, fullscreen, titles, popups, and per-surface input." Desktop mode for nested compositors. Clipboard text and PNG, CoreAudio forwarding, Retina scaling. Runtimes: Apple Container, Docker-compatible engines, OrbStack, SSH, Waypipe sockets. Ad-hoc signed, not notarized. | Honest limits from its README: "Apple Container does not currently provide guest GPU passthrough" and apps render with Mesa on the CPU, then SHM buffers upload to Metal. Rootless is for Wayland clients only, X11 apps need Xwayland inside Linux. "End-to-end input and display latency remains under investigation." Vulkan is a future goal. |
| [Wawona](https://github.com/Wawona/Wawona) | MIT, last push 2026-12-06, 294 stars, release v26.8.12. Native Wayland compositor for macOS, iOS and others; SSH plus Waypipe; nested desktops (Plasma, XFCE, COSMIC). Uses a Nix build. Per-window rootless mode on macOS **unverified**. | Wawona has its own [waypipe-rs port](https://github.com/Wawona/wwn-waypipe) with an IOSurface/Mach transport. |
| [Caker seamless windows](https://github.com/Fred78290/caker/pull/175) | Merged 2026-11-23, AGPL-3.0 repo. A headless wlroots compositor in the guest (software rendering) streams one pixel buffer per toplevel over vsock; the host makes one NSWindow per toplevel, popups as child panels, sends input back, text and MIME clipboard, fractional scale, XKB layout from the Mac layout. Runs on Virtualization.framework VMs. Not implemented per the PR: clipboard files, drag and drop, IME, host-driven scale changes between displays, and it snapshots the whole buffer into a CGImage per frame. Several paths were "not exercised". | This is the closest model of "WSLg on a Mac with vsock", and shows the work involved: guest agent, protocol, window manager, key maps. It is a pull request description, not a release I ran. |
| [wayvian](https://codeberg.org/drakulix/wayvian) | See A. GPU (Venus plus KosmicKrisp) into IOSurface. Alpha. | Only one using GPU accelerated windows on libkrun. |
| Owl, macland | No project found with these names in 2024 to 2026 searches (**unverified**; GitHub name searches returned nothing relevant, only a tiny [lucsoft/wayland-macos](https://github.com/lucsoft/wayland-macos), 1 star). | |
| Waypipe | Proxies the Wayland protocol over one socket, with `lz4` or `zstd` compression, and lossy video for dmabuf (`--video`: h264, vp9, av1). "Opaque, 10-bit, and multiplanar formats, among others, are not supported" for video ([man page](https://man.archlinux.org/man/waypipe.1)). Waypipe has no macOS port upstream. [waypipe-darwin](https://github.com/J-x-Z/waypipe-darwin) (49 stars, last push 2026-10-02) is a fork of 0.11.2 for macOS that keeps "Linux-only DMA-BUF, GBM, and video support disabled on macOS". | I could not read the upstream waypipe README (blocked). How it handles DMABUF between different GPUs is **unverified**; the macOS answer is "shm only". |
| sommelier / Crostini | ChromeOS nested compositor that "delegates compositing to a 'host' compositor" (Exo in Chrome). The link to the host is a Wayland socket or a VirtWL device. X11 apps go through Xwayland. `--scale` sets density, DPI is snapped to buckets ([README](https://chromium.googlesource.com/chromiumos/platform2/+/HEAD/vm_tools/sommelier/README.md)). Crostini architecture: concierge, maitred, tremplin, garcon over vsock gRPC ([developer guide](https://chromium.org/chromium-os/developer-library/guides/containers/crostini-developer-guide)). | On the Mac side you would have to be the "host compositor" that Exo is. cocoa-way, Wawona and wayvian are exactly that role. |

What would be needed on the Mac side to play the host role: a Wayland server (Smithay, wlroots port or custom) that handles `xdg_shell`, `wl_shm`, `linux-dmabuf` (or refuses it), `wl_data_device`, `wp_fractional_scale`, `text-input` for IME, cursor shape, and maps each toplevel to an NSWindow with Metal or CALayer content, plus key map and scale handling. All of this exists as open code in cocoa-way (GPL), Wawona (MIT) and wayvian (MIT, for the parts it owns).

### RDP RAIL, the way WSLg does it

WSLg is [microsoft/wslg](https://github.com/microsoft/wslg) (MIT; last release v1.0.71 on 2025-10-06; repo last pushed 2026-07-06). Its README describes:

- Weston with the RDP backend, extended to remote single windows, and a new "RAIL Shell" with no widgets of its own.
- FreeRDP as the RDP server library inside Weston.
- A PulseAudio server with sink and source plugins that move samples to the Weston RDP server.
- Clipboard integration in the Weston RDP backend.
- `WSLGd` starts Weston, PulseAudio and launches `mstsc.exe` on the host silently to keep the RDP connection up.
- RAIL puts pixels on the RDP transport. VAIL shares memory with the host through virtio-fs. "For WSLg only the VAIL support is effectively used." The RAIL path stays in libweston for other cases such as "remoting application from a Pi".
- GPU: a d3d12 Gallium driver in Mesa, with a "vGPU interops with the Weston compositor through system memory" copy, up to 50 percent overhead at 600 fps.

Source: [WSLg README](https://github.com/microsoft/wslg), [WSLg architecture post](https://devblogs.microsoft.com/commandline/wslg-architecture). The Weston code is a Microsoft fork ([microsoft/weston-mirror](https://github.com/microsoft/weston-mirror), `libweston/backend-rdp/`). Whether upstream Weston has the RAIL shell: **unverified**.

macOS clients:

- FreeRDP is at [3.34.1 (2026-12-01)](https://github.com/FreeRDP/FreeRDP). Its SDL3 client supports RemoteApp windows and is under active repair on this exact feature: [RemoteApp windows oversized on HiDPI, issue 14364 (closed 2026-12-01)](https://github.com/FreeRDP/FreeRDP/issues/14364), [popups close immediately, 13622](https://github.com/FreeRDP/FreeRDP/issues/13622), [second RemoteApp disconnects the first, 13764](https://github.com/FreeRDP/FreeRDP/issues/13764). The old native `client/Mac` (MRDPView) is a single-view client; I found no RAIL support in it (**unverified**). The FreeRDP wiki RemoteApp page documents `xfreerdp` only ([wiki](https://github.com/FreeRDP/FreeRDP/wiki/RemoteApp)).
- Whether SDL3 FreeRDP RAIL works well on macOS (window mapping, Dock, native menus, key handling) is **unverified**. I found no source that shows it.
- Microsoft's "Windows App" for Mac targets Windows servers and AVD; a Microsoft forum post says it cannot RDP to a Linux host ([techcommunity](https://techcommunity.microsoft.com/idea/azurevirtualdesktop/unable-to-rdp-to-linux-ubuntu/4285054), snippet only). Treat it as not usable.
- RAIL means: guest runs Weston with an RDP backend and RAIL shell; Tug daemon relays the RDP socket over vsock; a Mac RDP client shows windows. There is no GPU path (RAIL carries pixels, and VAIL needs virtio-fs shm that a Mac client cannot read). I found no shipping macOS product that does this for Linux apps.

### Other ideas

- SPICE: Apple's framework only gives a clipboard agent over SPICE, not a display protocol. UTM uses full SPICE (CocoaSpice) in its QEMU engine, showing one window per VM ([UTM release](https://github.com/utmapp/UTM/releases/tag/v5.0.9-2)). No per-window SPICE exists that I found.
- VNC per window: not a thing; VNC is per desktop. Xpra is the per-window X11 equivalent.
- Looking Glass style shared framebuffer: Linux and Windows hosts only (**unverified**, general knowledge). The macOS equivalent is IOSurface with a mach port, which wayvian uses.
- Android's approach: libkrun gfxstream is being tested with Android on macOS ([PR 844](https://github.com/libkrun/libkrun/pull/844)).
- Parallels Coherence and VMware Unity: see section B. Unity is removed, Coherence on Linux/Apple silicon is unclear.

---

## E. GPU acceleration for a Linux guest on Apple silicon

| Route | State | Source |
|---|---|---|
| Venus (Vulkan) over MoltenVK | Works for compute (Podman, llama.cpp) and for games (steamac, DXVK and vkd3d-proton over Venus on M4 Max, KosmicKrisp or MoltenVK). Needs a patched or very recent guest Mesa and a patched or recent virglrenderer. | [Podman docs](https://podman-desktop.io/docs/podman/gpu), [steamac status](https://github.com/fxgl/steamac/blob/main/manual/status.md) |
| MoltenVK status | Khronos deprecated it on 2026-11-25. It "still works", the GitHub repo is no longer maintained by Khronos, no new Vulkan versions or extensions. Still the choice for macOS before 26. | [Khronos blog](https://www.khronos.org/blog/from-portability-to-conformance-a-new-chapter-for-layered-vulkan-on-apple) |
| KosmicKrisp | Mesa Vulkan-on-Metal 4 driver by LunarG. Vulkan 1.4 conformant (CTS 1.4 passed Sep 2026), Apple silicon, macOS 26 or later only. Khronos now recommends it there. M1 and M2 have more issues. | [Khronos blog](https://www.khronos.org/blog/from-portability-to-conformance-a-new-chapter-for-layered-vulkan-on-apple), [Mesa docs](https://docs.mesa3d.org/drivers/kosmickrisp.html) |
| Who uses KosmicKrisp under a VM | steamac (default on macOS 26+) and wayvian. Vulkan 1.4 and extension gaps are patched in steamac's Mesa tree. | [steamac vulkan-drivers](https://github.com/fxgl/steamac/blob/main/manual/vulkan-drivers.md) |
| virgl (OpenGL) over ANGLE to Metal | ezvm does it on a VZ custom device. UTM QEMU engine ships virglrenderer, ANGLE-style GL and a CoreGL backend (UTM says "Apple CoreGL backend does not support Vulkan or DirectX"). | [ezvm](https://github.com/everettjf/ezvm/blob/main/docs/CUSTOM_VIRGL_ARCHITECTURE.md), [UTM](https://github.com/utmapp/UTM/releases/tag/v5.0.9-2) |
| OpenGL through Venus | steamac runs zink (GL on Vulkan) in the guest: "glxgears ~60 FPS", Xwayland with glamor. This is the usual answer for GL apps when only Venus is on. | [steamac status](https://github.com/fxgl/steamac/blob/main/manual/status.md) |
| gfxstream | In libkrun main (2.0 dev) and a macOS blob mapping PR is open. Not a proven macOS desktop route. | [PR 1053](https://github.com/libkrun/libkrun/pull/1053), [PR 740](https://github.com/libkrun/libkrun/pull/740) |
| Native context (DRM) | Needs a Linux host driver. Not on macOS. | [muvm](https://github.com/AsahiLinux/muvm) |
| Performance reports | Red Hat: compute at 75 to 80 percent of native ([article](https://developers.redhat.com/articles/2025/06/05/how-we-improved-ai-inference-macos-podman-containers)). steamac: new pipelines stutter once for 50 to 100 ms while Metal compiles, DX12 limited to feature level 12_0 on KosmicKrisp. UTM beta numbers from a Japanese blog were 76 fps OpenGL 4.1 vs 63 fps Vulkan 1.3 on M4 Pro ([applech2](https://applech2.com/archives/20260113-utm-v5-beta-1-support-vulkan-1-3-on-linux-vm-and-opengl-4-1-for-mac.html), snippet only). I found no desktop-compositor frame time numbers for libkrun. | |
| Presenting a guest frame without a copy | Not in stock libkrun (the display backend wants a CPU copy). Proven pieces exist: wayvian's GPU blit from a Venus Metal texture into an IOSurface, ezvm's EGLImage over a Metal texture (no CPU readback). steamac copies rows from the blob's shm mapping in the VMM into the display frame (patch 0003 text). A pure zero-copy handoff, where the guest scanout blob and a Mac IOSurface are the same memory, is not demonstrated anywhere I found (**unverified**). |

---

## F. Audio, clipboard, input, HiDPI, drag and drop, files and links

What each reference uses. Only items with a source are stated as fact.

| Concern | WSLg | Crostini | muvm | steamac or wayvian or Caker (macOS) | Likely Tug route |
|---|---|---|---|---|---|
| Audio | PulseAudio with RDP sink and source plugins ([WSLg](https://github.com/microsoft/wslg)) | I could not confirm virtio-snd or CRAS details (**unverified**) | PipeWire bridge over cross-domain, `PULSE_SERVER` support ([muvm 0.7.0](https://github.com/AsahiLinux/muvm/releases/tag/muvm-0.7.0)) | steamac: virtio-snd to CoreAudio (patch 0009). cocoa-way: CoreAudio relay. | virtio-snd with the steamac CoreAudio patch, or a PulseAudio socket over vsock to a Mac helper (cocoa-way style). |
| Clipboard | RDP clipboard in Weston, text, HTML, bitmap in 2021 ([WSLg post](https://devblogs.microsoft.com/commandline/wslg-architecture)) | Through sommelier and Exo (data device) | X11 selections through the X11 bridge (**unverified**) | steamac: virtio-console `fx.clipboard`, text 1 MiB and PNG 16 MiB. wayvian: Wayland data device in host compositor. Caker: MIME clipboard in its protocol. cocoa-way: text and PNG up to 64 MiB. VZ: Spice agent. | Guest agent over vsock plus NSPasteboard. Skip concealed items as steamac does. |
| Keyboard layout | RDP sends layouts; a 2021 report shows ABNT2 breakage ([GNOME thread](https://discourse.gnome.org/t/how-to-set-keyboard-layout-in-the-terminal/9286/2), snippet only) | Not found | Not found | steamac maps Mac input sources to XKB layouts, max 4, and sends them to the guest ([desktop-mode.md](https://github.com/fxgl/steamac/blob/main/manual/desktop-mode.md)). Caker has `SeamlessKeyboardLayout` and a macOS keycode to evdev map. wayvian ships `xkbgen`. | Send keys as evdev (physical) and set an XKB layout in the guest from the Mac input source. |
| Input method (IME) | Lacked IME in 2021 ([ctrl.blog](https://www.ctrl.blog/entry/wslg-desktop-apps/)); current state unknown | Not found | Not found | Caker: "IME" listed as not implemented. steamac counts an input method as the layout it types with. | Hardest item for per-window mode: needs `text-input-v3` or an X input method bridge. Treat as post-v1. |
| HiDPI | RDP scale factor | `--scale` and DPI buckets in sommelier | Not found | steamac: guest resolution follows the window times the backing scale, constant DPI via EDID. wayvian: fractional scale handler. Caker: fractional scale. cocoa-way: Retina scaling. FreeRDP RemoteApp HiDPI bugs were fixed in Dec 2026 ([14364](https://github.com/FreeRDP/FreeRDP/issues/14364)). | Fractional-scale-v1 on the host compositor plus EDID for full VMs. |
| Drag and drop | Not supported in 2021 | Not found | Not found | Caker: "not implemented". cocoa-way, wayvian: not stated. | Not supported by any macOS reference found. Leave out of v1. |
| File dialogs, files | Windows drives mounted in `/mnt`; no portal bridge found | garcon "opening files" over gRPC ([README](https://chromium.googlesource.com/chromiumos/platform2/+/HEAD/vm_tools/README.md)) | Not found | steamac: one shared folder over virtio-fs. RiftVM: shared folders and "Import Files". | Tug's bind mounts already give shared files; GTK file dialogs show Linux paths. An xdg-desktop-portal backend that opens the Mac chooser is **unbuilt in all references**. |
| Open link on the Mac | `wslview` style helper (general knowledge, **unverified**) | garcon handles URL and file intents (README says "handling intents, opening files") | Not found | RiftVM: notifications through guest agent. | `xdg-open` shim in the guest that sends the URL over vsock to the agent, then `open` on the Mac. Small. |

---

## G. Boot and images for full VMs

### EFI under libkrun

- `krun_set_firmware(ctx, path)` loads an EFI image ([header](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/include/libkrun.h)). krunkit ships `edk2/KRUN_EFI.silent.fd` as the firmware and installs it next to the binary ([krunkit Makefile](https://github.com/libkrun/krunkit/blob/main/Makefile)). The README names a "libkrun-efi" variant "that bundles OVMF/EDK2 ... only available on macOS", but the Homebrew formula builds plain `libkrun` and krunkit passes the firmware path, so the variant name may be stale (**unverified**). The firmware binary is checked into the krunkit repo; I did not check its licence (EDK2 is BSD-2-Clause-Patent; the build recipe for this specific file is not documented in what I read).
- Direct kernel boot: `krun_set_kernel` takes RAW, ELF, PE_GZ, IMAGE_BZ2, IMAGE_GZ and IMAGE_ZSTD, plus an initramfs and command line ([header](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/include/libkrun.h), [external_kernel.c](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/examples/external_kernel.c)). EFI is the simpler path for distro disk images because GRUB or systemd-boot picks the distro's own kernel and updates keep working. The upstream example is [boot_efi.c](https://github.com/libkrun/libkrun/blob/c4d283c233bc0ae1993c289ec2a1b4da2242f1f8/examples/boot_efi.c).
- Disk formats: raw, qcow2 and flat VMDK in libkrun (`KRUN_DISK_FORMAT_*`, with a security note that non-raw images can reference other files). Apple's framework takes raw only (section B). Tug uses a raw sparse `data.img` already.
- Sync mode: libkrun on macOS defaults to `fsync`; krunkit exposes `sync=full|relaxed|none` ([usage.md](https://github.com/libkrun/krunkit/blob/main/docs/usage.md)).

### Distro kernel vs Tug's kernel

Tug's guest kernel config ([config-arm64](/Users/kratos/hehe/tug/guest/kernel/config-arm64)) has `CONFIG_VIRTIO_INPUT=y`, `CONFIG_INPUT_EVDEV=y`, `CONFIG_HID=y`, `CONFIG_VIRTIO_BALLOON=y`, `CONFIG_VIRTIO_FS=y`, `CONFIG_VIRTIO_VSOCKETS=y`. It has `# CONFIG_DRM is not set`, `# CONFIG_FB is not set`, `# CONFIG_SOUND is not set` and `# CONFIG_UDMABUF is not set`. So:

- For a full desktop VM, boot the distro's own kernel through EFI. Its virtio-gpu (DRM), virtio-input and virtio-snd drivers are already built.
- For feature 2 (apps from containers in the shared VM) Tug's kernel needs `DRM`, `DRM_VIRTIO_GPU` and `UDMABUF` if a virtio-gpu cross-domain channel is used, and `SND` plus `SND_VIRTIO` for virtio-snd. A vsock-only design needs none of these. A 16K page variant exists in Tug (`config-arm64-16k`), the default is 4K.
- The steamac guest kernel is its own build with GPL patches ([architecture.md](https://github.com/fxgl/steamac/blob/main/manual/architecture.md)).

### Images

- Installer ISOs: work in the Apple sample through a USB mass storage device. With libkrun you attach the ISO as a second virtio-blk and boot EFI; I found no libkrun example installing from an ISO (**unverified**), though krunkit supports a second disk.
- Cloud images: Ubuntu, Debian and Fedora publish arm64 cloud images that need cloud-init data (a seed ISO or SMBIOS strings). krunkit has `krun_set_smbios_oem_strings` ([context.rs](https://github.com/libkrun/krunkit/blob/main/src/context.rs)) which fits systemd credentials, the way wayvian passes `systemd.set_credential` on the kernel command line. Lima and Tart ship cloud-image flows on Virtualization.framework ([Tart FAQ](https://raw.githubusercontent.com/cirruslabs/tart/main/docs/faq.md)).
- Known to boot and show a desktop in a VM on Apple silicon: Fedora 44 Workstation with GNOME on krunkit ([steamac patch 0001 text](https://github.com/fxgl/steamac/blob/main/host/libkrun/patches/0001-rutabaga_gfx-back-2D-resources-with-Rutabaga2D-when-.patch), with the Rutabaga2D fix), SteamOS with Plasma ([desktop-mode.md](https://github.com/fxgl/steamac/blob/main/manual/desktop-mode.md)), Arch with Hyprland (Omarchy, [RiftVM](https://github.com/riftvm/riftvm)), Ubuntu Desktop, Debian, Fedora under Apple's framework ([Apple sample](https://developer.apple.com/documentation/virtualization/running-gui-linux-in-a-virtual-machine-on-a-mac)), Ubuntu Desktop under VirtualBuddy ([README](https://github.com/insidegui/VirtualBuddy)). For libkrun with Venus, a guest needs a Mesa with the Venus driver that handles Apple's host (page size 16K, host-visible memory); Podman needs a patched Mesa from a COPR repo, wayvian a Mesa patch, steamac its own Mesa tree. Stock distro Mesa on libkrun + Venus on macOS: **unverified**.

---

## Options per feature

### Feature 1: full Linux VM with a display

| Approach | What exists today | What Tug must build | Risk | Licence of the reusable parts |
|---|---|---|---|---|
| 1a. Virtualization.framework VM with `VZVirtualMachineView` | Apple sample; UTM, VirtualBuddy, Tart, Lima do it. Resize, system keys, USB kbd and pointer, virtio sound, Spice clipboard, EFI, Rosetta, nested virt, shared folders. | A second VM backend in Swift: disk and EFI store layout, ISO install flow, window and menu UI, network (vmnet attachment, macOS 26), `spice-vdagent` guidance. No libkrun change. | Low. No GPU, so desktops run on llvmpipe, one scanout only. Tug already rejected VZ for the Docker VM because the balloon does not return memory; desktop VMs do not need that. | Apple API, nothing to license. |
| 1b. libkrun virtio-gpu + own Swift display backend (steamac pattern) | steamac runs Plasma and games in a window on the same libkrun commit, with Venus 3D, CoreAudio, clipboard, resize, keyboard layout sync. krunkit gives EFI boot and Venus compute only. | Build libkrun with `gpu,input,snd,efi` features (needs virglrenderer-krun, libepoxy, MoltenVK or KosmicKrisp). Port the needed steamac patches (SET_SCANOUT_BLOB, Rutabaga2D, resize, CoreAudio, Venus blob mapping) onto Tug's patch stack. Write the display backend and NSEvent to evdev input, window, pointer capture, clipboard agent, guest Mesa/Venus packaging. | Medium to high. 3D needs a patched guest Mesa. Maintaining about 25 libkrun patches, plus a virglrenderer fork until upstream releases. Kernel panics on unhandled GPU commands. | libkrun and steamac: Apache-2.0. virglrenderer, Mesa: MIT. steamac kernel patches GPL-2.0 (only the guest). |
| 1c. Virtualization.framework + `VZCustomVirtioDevice` virtio-gpu (RiftVM, ezvm pattern) | Shipped by RiftVM (one distro, macOS 27 only). ezvm documents the design with ANGLE and virglrenderer and no CPU readback. Keeps Rosetta, nested virt, USB passthrough, Apple's balloon and window. | Implement a virtio-gpu device on the new API (queues, blob shared memory, display events), feed virglrenderer and ANGLE or a Venus renderer, present into a Metal layer, solve input (the beta API has no virtio-input config writes). Requires macOS 27, but Tug says "macOS 26 or later". | High. New API in 2026, only two small projects have done it, beta limits are documented. Venus (Vulkan) on this path is not shown by anyone; ezvm is OpenGL (VirGL). | MIT (ezvm, RiftVM). Apple API. |
| 1d. Ship a QEMU engine like UTM | UTM does all of it. | Embed or drive QEMU. Not a fit for a 0.33 s boot, small footprint product. | High effort, large binary. Listed only for completeness. | GPL-2.0 (QEMU). |

### Feature 2: Linux app windows as native Mac windows

| Approach | What exists today | What Tug must build | Risk | Licence of the reusable parts |
|---|---|---|---|---|
| 2a. Wayland over vsock, Mac compositor (cocoa-way, Caker model) | cocoa-way works with Docker, OrbStack and Apple Container, with clipboard and CoreAudio. Caker did the same over vsock on VZ. Software rendering only. | In the guest: a Wayland proxy (waypipe, own proxy, or wlroots headless like Caker) and `xwayland-satellite` or Xwayland for X11 apps; a socket mounted into the container. On the Mac: a Smithay or custom Wayland server in Tug's daemon or helper app, NSWindow per toplevel, scale, key map, clipboard, audio, `xdg-open` shim. Tug already has vsock and a Go guest agent. | Medium. Mature building blocks. CPU rendering and copies mean heavy apps are slow. IME, drag and drop and file dialogs are open everywhere. | cocoa-way GPL-3.0 and Caker AGPL-3.0 (read, do not copy unless Tug adopts those). Wawona and wayvian MIT. Smithay MIT (**unverified** this session). waypipe MIT (Arch page). |
| 2b. libkrun cross-domain Wayland + Mac compositor (wayvian model) | wayvian: Venus GPU, dmabuf as Metal textures blitted to IOSurface, SHM as copies. Needs the libkrun cross-domain Wayland channel (stock path is an env socket) and a guest `wl-cross-domain-proxy`. | Enable virtio-gpu in Tug's shared VM, a Mac compositor listening on the cross-domain socket, guest packaging (Mesa with Venus, proxy), kernel with DRM and DMABUF, plus 2a's integration work. Pulls in Section 1b's patch and dependency set. | High. Alpha code, forks of libkrun and virglrenderer, patched Mesa. The cost is paid in the one shared VM that Tug wants small and idle. GPU memory and boot cost of having virtio-gpu always on is not measured. | MIT for wayvian parts; Apache-2.0 libkrun; MIT virglrenderer and Mesa. |
| 2c. RDP RAIL (WSLg model) | WSLg ships it for Windows only. Weston RDP RAIL code is in Microsoft's Weston fork. FreeRDP SDL3 client does RemoteApp and is being fixed now. No product does this on macOS that I found. | Weston with RDP backend and RAIL shell in the guest, RDP over vsock, a Mac client with per-window mapping (FreeRDP SDL3 or custom), PulseAudio RDP sink, clipboard channel. | High. Unknown macOS client quality, no GPU, big guest dependency. Research value only. | WSLg MIT; FreeRDP Apache-2.0 (general knowledge); Weston MIT. |
| 2d. X11 only: XQuartz or Xpra | XQuartz 2.8.6 and 2.8.7 RC, OrbStack documents the manual setup. Xpra 7.0.1 with a macOS client. | Bridge the guest X socket to XQuartz over vsock (small), or ship an Xpra server image and launch the client. | Low effort, mediocre result: no GL beyond software, Xpra client rough on macOS (no Dock per app, blurry on 4K), XQuartz install is a separate user step. | XQuartz X11 style; Xpra GPL-2.0. |

---

## Facts that surprised me

1. The steamac patch series is written for exactly Tug's pinned libkrun commit (`c4d283c2`, tag v1.19.8). It already contains the macOS CoreAudio sound backend, blob scanouts, live display resize and Venus blob mapping.
2. Stock v1.19.8 panics the VMM on `SET_SCANOUT_BLOB` and cursor commands (the source has `panic!` for them). krunkit ignores its own `--device virtio-gpu` and `virtio-input` flags and always starts a compute-only Venus GPU.
3. macOS 27 added custom virtio devices with shared memory regions, and within weeks two projects built a Linux 3D virtio-gpu on them (RiftVM, ezvm). Apple's own graphics device still allows one scanout and no acceleration.
4. Khronos deprecated MoltenVK on 2026-11-25, and KosmicKrisp is Vulkan 1.4 conformant. Anything Tug builds for a GPU should target KosmicKrisp on macOS 26 and later.
5. Upstream virglrenderer merged macOS Venus support during 2026, but the newest tag is still 1.3.0 from February.
6. OrbStack has "no GPUs at all" for machines and has left the GUI issue open since 2023, so a GUI would be a real difference.
7. wayvian and steamac, the two libkrun GUI projects, both needed a patched guest Mesa. Podman's compute path needs one too. A stock distro install showing a Venus-accelerated desktop on macOS was not found.
8. WSLg itself uses VAIL (shared memory through virtio-fs), not network RAIL, so copying its design for a Mac means taking the slower RAIL path that WSLg built first and set aside.

---

## Open questions I could not settle

1. Does the display work in libkrun main (2.0) get a macOS backend or a texture or IOSurface handoff upstream, or will every macOS user keep the CPU copy? Nothing in upstream issues says so.
2. Can the steamac patches be taken one at a time onto Tug's patch stack without their full set? Which of them are tied to their Mesa and virglrenderer forks (0002 and 0003 look tied to the virglrenderer shm approach)?
3. Does a stock Fedora, Ubuntu or Debian desktop show 3D (zink on Venus) on libkrun and macOS without custom Mesa? The Venus driver in distro Mesa may need Apple specific fixes. Not shown anywhere I found.
4. What does an always-on virtio-gpu cost the shared Docker VM in idle memory, idle CPU and boot time? Tug's targets are 0.33 s boot and under 1 percent idle CPU. Not measured by anyone.
5. How well does the FreeRDP SDL3 client handle RemoteApp on macOS, and does upstream Weston have the RAIL shell? Not verified.
6. Is the Xpra macOS client's seamless mode good enough today? Open issues suggest rough edges, but I did not run it.
7. XQuartz: current HiDPI behaviour and speed on Apple silicon, and whether direct GL still works on macOS 27. No current source found.
8. Does Apple plan 3D for Linux guests in macOS 27.x or 28? Nothing official found. The custom device API is the only route today.
9. Zero-copy presentation: can a Venus-backed guest scanout and a Mac IOSurface share the same memory? Wayvian shows a GPU blit, not sharing.
10. Licences of wayvian's forks, wl-cross-domain-proxy and the krunkit EFI firmware build were not readable. Also `cocoa-way` is GPL-3.0 and `caker` is AGPL-3.0, which matters if Tug wants to reuse code instead of ideas.
11. Crostini audio path and WSLg drag and drop, IME and layout status in 2026 are older than a year or not found.
12. Parallels Coherence for Linux guests on Apple silicon and VMware Fusion Linux 3D details rest on search snippets and a 2022 era review.
13. Tug's minimum is macOS 26, but custom virtio devices, USB passthrough and Secure Boot APIs need 27. Whether Tug may require 27 for desktop VMs is a product decision.

## Source files read locally

- `/Users/kratos/hehe/tug/README.md`, `PLAN.md` (Parked for last, Phase 1), `vendor/libkrun/build.sh`, `guest/kernel/config-arm64`.
- macOS 27.0 SDK headers: `/Library/Developer/CommandLineTools/SDKs/MacOSX27.0.sdk/System/Library/Frameworks/Virtualization.framework/Headers`.
