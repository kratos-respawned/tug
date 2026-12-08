# Linux desktops and Linux app windows: plan

Written 2026-12-06 on the M4 Pro, macOS 27.0.1. It covers the two parked display items in `PLAN.md`: full Linux VMs with a display, and Linux apps shown as native Mac windows. Every fact the plan leans on is in the verified table at the end with how it was checked. Anything not checked is in the unverified table and has a spike that proves it before code is built on it.

The research file `research/linux-gui.md` landed after the first draft. Its leads that change this plan were checked and folded in: the steamac patch set for Tug's exact libkrun commit, the custom virtio-gpu projects on macOS 27 (ezvm, RiftVM), wayvian, and Caker's seamless windows. It does not cover wprs or virtio-fs DAX on macOS, which this plan uses. Section 8 says which of its claims were confirmed here.

## 1. What the user gets

**Desktop VMs.** `tug vm create ubuntu --iso ~/Downloads/ubuntu-26.04-desktop-arm64.iso`, then `tug vm open ubuntu`. A Mac window opens with the distro's installer, then its desktop. It is a real virtual machine with its own kernel. The window is sharp on a Retina screen, resizes live, plays sound, and shares the clipboard with the Mac. Intel Linux programs run through Rosetta. Closing the window suspends the VM to disk, so a closed VM costs no memory and no CPU, and opening it again takes a second or two. Graphics are drawn by the CPU in the first version: fine for an editor, a terminal and a browser, not for games.

**Machines.** `tug machine create dev --image ubuntu:24.04`, then `tug machine shell dev`. A machine is a full distro with systemd, a user with sudo and installed packages that stay. It starts in under a second and costs almost no memory of its own, because it shares Tug's one VM and kernel with the containers. The Mac's `/Users` is there at the same path. Every Tug feature works on it: `tug clock --machine dev -30d`, x86 machines through FEX, ports on localhost, `host.docker.internal`. This is what OrbStack calls a Linux machine and what WSL calls a distro.

**App windows.** Install a GUI program in a machine (`sudo apt install gimp`) and a `GIMP.app` appears in `~/Applications/Tug Apps`, so Spotlight, Launchpad and the Dock find it. Start it and GIMP opens as a normal Mac window with its own Dock icon. No Linux desktop is visible. It also works for containers: `tug app run --image my-image -- gedit`, or `docker run --label tug.gui=true ...`. Copy and paste work both ways, sound plays, Cmd+C and Cmd+V do what a Mac user expects, and an app can run on a shifted clock (`tug app run --clock -30d ...`), which is the licence check case that started Tug.

## 2. Decisions

### 2.1 Full VMs run on Virtualization.framework, one helper process per VM

Chosen: option (c), both engines, split by purpose. Containers, machines and app windows stay on libkrun. A desktop VM that the user opens on purpose runs on Apple's framework.

Evidence:
- The framework gives a complete 2D desktop with almost no Tug code. The probe built a Linux configuration with EFI boot, a 2880x1800 virtio-gpu scanout, USB keyboard, pointer, virtio sound, the SPICE clipboard port, balloon, vsock, NAT network and a virtiofs share. `validate()` passed on macOS 27.0.1. `VZVirtualMachineView` handles the keyboard, mouse, scroll, gestures, live resize (`automaticallyReconfiguresDisplay`) and HiDPI.
- `validateSaveRestoreSupport()` passed for that same configuration. So "close the window" can mean "suspend to disk". That removes the reason the framework lost in phase 1: its balloon did not return memory, but a suspended VM holds none.
- Rosetta is installed on this Mac (`VZLinuxRosettaDirectoryShare.availability` is `installed`) and the framework is the path Apple licenses it for.
- Stock libkrun's display path is not ready for a desktop. At the pinned commit and at upstream main, `GpuCommand::UpdateCursor` and `MoveCursor` end in `panic!("... unimplemented")` in `src/devices/src/virtio/gpu/worker.rs`, and so does `SetScanoutBlob`. A stock desktop uses the cursor plane within seconds of starting. There is no way to change a display's size after boot. Sound has only a PipeWire back end at the pin, which does not exist on macOS, and upstream main removed the in-process sound device (`src/devices/src/virtio/snd` is gone).
- Those gaps have been closed by someone else, for Tug's exact commit. steamac (Apache-2.0, 3.5k stars, pushed 2026-12-05) carries 25 libkrun patches on `c4d283c2`: blob scanouts and cursor queue (0003), live display resize (0007), a CoreAudio sound back end (0009 and five more), Venus blob mapping on macOS (0002, 0004). It shows a GPU accelerated desktop in a Mac window on libkrun. But it is a games launcher for one guest image (SteamOS) with its own patched Mesa, kernel and KosmicKrisp. A stock Ubuntu or Fedora desktop with acceleration on libkrun is shown by nobody. Tug would still write the Swift display and input host, a clipboard agent and EFI boot, and would carry a second large patch series that moves almost daily.

What the user feels, side by side:

| | Virtualization.framework | libkrun |
|---|---|---|
| Time to a working desktop | Days | Weeks, with patches to carry |
| 2D smoothness, HiDPI, resize | Apple's view, native | Tug's own Metal view, on steamac's resize and cursor patches |
| GPU for the guest | None from Apple on macOS 27 (headers and the WWDC26 session name none) | Venus. Shown working for a desktop by steamac with a patched guest Mesa. Not shown with a stock distro. |
| Sound, clipboard | Built in | Sound through steamac's CoreAudio patches. Clipboard is Tug's to write. |
| Stock ISO boot | EFI, built in | EFI firmware file needed, no boot menu display unless the firmware has a virtio-gpu driver |
| Memory while open | Grows to the VM's size and stays | Returns through free page reporting |
| Memory while closed | Zero (suspended to disk) | Zero only if stopped |
| x86 programs | Rosetta | FEX or QEMU, user installs it |
| Code Tug owns forever | About 800 lines of Swift | About 2k to 3k lines of Swift, up to 25 more libkrun patches, and possibly a guest Mesa build |

Rejected for the first version: (b) libkrun for everything. Its one real advantage is GPU acceleration, and that is proven only with a custom guest image, not with the stock distros the user will install. Everything else is more code and more patches to carry, on an upstream that is rewriting its API (the public header changed by 2207 lines between the pin and main). It is the best candidate for a second, accelerated engine, and phase 6 decides that with steamac's patches as the starting point.

Also not chosen now: a third route, Apple's framework plus Tug's own virtio-gpu device on the new macOS 27 custom device API. ezvm and RiftVM (both MIT) do this with virglrenderer and ANGLE and get OpenGL in the guest while keeping Apple's VM, Rosetta and suspend. It needs macOS 27 (Tug's minimum is 26), the API is months old, and only two small projects use it. Phase 6 looks at it next to the libkrun route.

Rejected: (a) the framework for everything. It cannot run Tug's shared container VM well (phase 1), and its per-VM memory cost makes it wrong for machines and app windows.

The honest limit: a desktop VM has no GPU acceleration. See 2.4.

Process model: one helper app per running VM (`Tug VM.app`, executable `tugvm`). The framework's view must live in the process that owns the VM, a VM should survive the main Tug app quitting, and each VM then gets its own Dock icon and window the way Parallels does it. `tugd` is not involved.

### 2.2 Machines are system containers in the shared VM. Desktop VMs are separate. Headless machines come first.

Two different things are both useful, and they should not be forced into one:

- A **machine** is a persistent distro with systemd inside Tug's existing VM. It shares the kernel. This is how OrbStack machines and WSL2 distros work. It costs almost no memory of its own, starts in under a second, and every Tug feature already applies to it because it is a container as far as the kernel is concerned: the time namespace patch gives it a clock, `/Users` is the same virtiofs share, FEX runs an amd64 machine, free page reporting returns its memory. It cannot run another kernel, load kernel modules, or boot an installer ISO.
- A **VM** is a real virtual machine with its own kernel and a display. It costs its own memory while open.

Why machines and not only containers: GUI apps need a home where `apt install` sticks. A Docker container is thrown away by habit. WSLg and Crostini both put apps in a persistent distro for this reason. So machines are the natural source of app windows, and they must exist before app windows are worth much.

Why a machine does not get a desktop of its own: a desktop environment is a compositor. Inside a system container it would have to run nested inside Tug's compositor (GNOME removed `--nested` in 49, KDE works windowed, X11 desktops run in rootful Xwayland). That is a desktop with rough edges, no login manager and double compositing in software. The user asked for "a Linux VM with display", and a real VM on the framework gives the real thing for less work. A nested desktop in a machine would still work as a side effect of app windows (the desktop is just one big toplevel), so nothing blocks it, but it is not a goal.

How a machine runs (decided here because it shapes phase 2):
- Its root filesystem is a directory on the data disk, `/var/lib/tug/machines/<name>/rootfs`. Not a Docker container layer, because `docker system prune` deletes stopped containers and would delete a stopped machine.
- The guest agent runs it with `runc` (already in the rootfs) from a bundle Tug writes: private pid, mount, uts, ipc, cgroup and time namespaces, and the VM's own network namespace. Sharing the network namespace is what WSL2 does. A server in the machine is then on the VM's address, the agent forwards its listening ports to the Mac's localhost through the existing port request path, and containers' published ports are at `localhost` inside the machine. No new bridge, no new DNS.
- The machine does not get `CAP_NET_ADMIN`, so its systemd cannot reconfigure the VM's interfaces.
- The root filesystem is made with the Docker engine Tug already has: build a small per-family Dockerfile on top of the official image (`ubuntu:24.04`, `debian:13`, `fedora:43`, `alpine:3.22`, `archlinux`) that adds systemd, dbus, sudo and locales, then export it. No second image server and no new image format. `--arch amd64` builds the amd64 image and the machine runs under FEX.

Rejected: a separate VM per machine. It costs a kernel and page cache each, takes seconds to boot, and loses the clock patch, the bind mount work and FEX unless every machine also runs Tug's kernel, at which point it is a slower system container.

Rejected: machines as plain Docker containers. Simplest, but stopped machines would be one `docker system prune` from deletion and they would clutter `docker ps`.

### 2.3 App windows: a Tug compositor in the guest, a Swift window host on the Mac, Tug's own small protocol between them

Chosen: the guest runs a headless Wayland compositor per app session (`tug-compositor`, Rust on Smithay, started from the server half of wprs). It does not draw anything. It handles the Wayland protocol with the app, and sends window metadata and changed pixel regions to the Mac over vsock. A Swift program on the Mac (`tugapp`) turns each toplevel into an `NSWindow` and each popup into a child window, and sends input back. This is the same shape as WSLg (Weston with the RAIL shell in a system distro, a window client on the host) and as wprs.

Where each end lives:
- The compositor and Xwayland run in the VM's root filesystem, not in the user's container or machine. Their sockets are bind mounted into the container or machine, and `WAYLAND_DISPLAY`, `DISPLAY`, `XDG_RUNTIME_DIR` and `PULSE_SERVER` are set. So any image works without installing a display server. WSLg and Crostini do exactly this.
- The Mac end is one host process per launched app, so each Linux app has its own Dock icon and menu bar name.
- Pixels go straight from the guest to the host process over a second vsock port mapped to `~/.tug/run/gui.sock`. `tugd` is not in the pixel path.

The candidates, compared:

| | Tug compositor + Tug protocol (chosen) | Mac-side Wayland compositor (own, or waypipe to one) | RDP RAIL (Weston fork + FreeRDP) | X11 (XQuartz, Xpra) |
|---|---|---|---|---|
| What exists to reuse | Smithay (MIT), wprs server half (Apache-2.0, last push 2026-08-31), its Xwayland bridge. Caker merged the same design in November 2026 (wlroots in the guest, vsock, one `NSWindow` per toplevel), which shows it works, but it is AGPL-3.0, so read only. | Cocoa-Way 2.1.3 does this today with waypipe and a rootless mode, but it is GPL-3.0. Wawona is MIT and active, its per-window mode on macOS is unconfirmed. wayvian (MIT, alpha, 4 commits) does it over virtio-gpu with GPU buffers. Owl is dead. | Guest side complete in Microsoft's Weston fork. No good Mac RAIL client: the FreeRDP Cocoa client is deprecated, RAIL in the SDL client is unconfirmed on macOS. | Works today |
| Latency | One hop. About 25 to 40 ms key to screen at 60 Hz, estimated. | Same | Higher: RDP encode and its own pacing. WSLg feels slightly behind. | XQuartz is fine locally |
| Frame rate | 60 fps for normal UI over vsock with damage and LZ4. Full window video is CPU heavy until phase 5. | Same limits | Similar | Fine |
| HiDPI | Sharp. Output scale 2 and fractional scale protocol. | Sharp | Integer scales, blurry cases known in WSLg | Blurry on Retina by default |
| Clipboard | Text and images through `NSPasteboard` | Same | Built in | Text |
| Mac input methods | Through text-input-v3, later phase | Same | Weak | Weak |
| Popups, menus | Positioned by Smithay in the guest, shown as child windows | Tug would write the positioner rules itself in Swift | Works | Works |
| Drag and drop | Between windows of one app in v1. Finder files later, cheap because `/Users` is the same path on both sides. | Same | Limited | Limited |
| X11-only apps | Xwayland in the guest, bridged to toplevels by wprs's `xwayland-xdg-shell` or xwayland-satellite (MPL-2.0) | Same bridge, still in the guest | Built in | Native |
| Audio | Separate small channel (2.3.1) | Separate | Built in (PulseAudio RDP modules) | None |
| GPU apps | Later: Venus in the VM, compositor reads the buffer back | Same | Same idea, WSLg v1 also copies through system memory | No |
| Code Tug owns | About 5k lines Rust (on a fork) and 4k lines Swift | About 8k to 10k lines Swift implementing every Wayland interface by hand, or a GPL dependency | A libfreerdp build plus a RAIL window host, tied to a Microsoft fork of old Weston | Nothing, and nothing can be fixed |
| Licence | Clean. Apache-2.0 and MIT in the guest, only Tug's Swift on the Mac. | Cocoa-Way cannot be linked or shipped inside Tug | FreeRDP is Apache-2.0, fine | XQuartz is a separate install |

Strongest reason for the choice: the hard part of this feature is Wayland and X11 behaviour (popups, grabs, subsurfaces, selections, Xwayland window management). Putting that part in the guest lets a maintained Linux library do it, and leaves the Mac side as a plain window host that Tug can write in idiomatic Swift. A Mac-side compositor would make Tug reimplement that behaviour in Swift.

Rejected with reasons:
- **Mac-side Wayland compositor, own code.** Best possible result in theory, most code to own, and no library help on macOS (libwayland needs epoll and signalfd shims).
- **Cocoa-Way plus waypipe.** The most finished existing thing and worth a look as a quality reference in the phase 0 spike. GPL-3.0 rules it out as a part of Tug, and its authors say latency is still under investigation.
- **wayvian's model (Wayland through virtio-gpu cross-domain to a Mac compositor).** The only design with GPU buffers end to end. It needs a virtio-gpu device, forks of libkrun and virglrenderer and a patched Mesa in the always-on shared VM, and it is alpha. Too much risk for a first version. Its buffer handoff (a Metal texture blitted into an `IOSurface`, passed by Mach port) is the reference for phase 6.
- **RDP RAIL.** It ships to millions of Windows users, but only because Windows has a first-class RAIL client. On the Mac Tug would embed FreeRDP and still write the window host, and it would inherit WSLg's known resize and scaling roughness.
- **X11 through XQuartz or Xpra.** Blurry on Retina, a separate install, nothing for Wayland-only apps. Useful only as a zero-code baseline.

Upgrade path: the wire protocol separates window metadata from pixel transport. Phase 5 swaps the pixel transport for shared memory without touching the window code. Phase 6 adds GPU buffers. The compositor can later accept more Wayland protocols without any Mac change.

#### 2.3.1 The pieces around the windows

- **Sound.** PulseAudio in the VM root filesystem, one server for all GUI sessions, its socket mounted into GUI containers and machines. It streams raw PCM (48 kHz, 16 bit, stereo) over a vsock port to `tugd`, which plays it with `AVAudioEngine`. Expected delay 40 to 80 ms. Microphone is not in the first version.
- **Keyboard.** The host sends physical key codes (macOS virtual key to evdev, a fixed table) and the guest uses an xkb layout chosen from the Mac's current input source. Default `"appKeys": "mac"`: Cmd+C, V, X, A, Z, S, F, W, T, N and the like are sent as Ctrl plus the key, Cmd+Q closes the app. `"appKeys": "linux"` sends Cmd as Super.
- **Decorations.** Apps that accept server-side decorations get a normal Mac title bar. Apps that draw their own header bar (GNOME apps) get a borderless Mac window cropped to the app's window geometry, with the Mac shadow, and drag and resize requests mapped to `NSWindow`.
- **Frame pacing.** The host sends a frame tick per visible window from a display link. Hidden and minimised windows get none, so apps stop drawing.
- **Launchers.** A `.app` shim per Linux app (section 2.6).

### 2.4 GPU: software rendering in the first version, with honest limits

**App windows.** Linux productivity apps mostly draw with the CPU anyway. Tug sets the environment so they do: `GSK_RENDERER=cairo` (GTK4), `QT_QUICK_BACKEND=software`, Firefox's software WebRender, Chromium and Electron with GPU compositing off, JetBrains IDEs on Java2D. A window is far smaller than a screen, and only changed regions cross to the Mac. Expected: 60 fps for typing, scrolling and menus. Apps that need OpenGL get Mesa's llvmpipe if their image has it: fine for `glxgears`, not for games.

**Desktop VMs.** GNOME and KDE composite with OpenGL, so the whole screen goes through llvmpipe. A 2880x1800 frame is 5.2 million pixels, 20.7 MB. No measurement exists yet for this Mac (the boot probe was skipped because the load average was above 8). The only anchor is Asahi Linux's 2022 release, which ran a composited desktop at native Retina sizes on an M1 with software rendering and called it "surprisingly usable" and "doesn't feel sluggish at all". Estimate for 6 vCPUs of an M4 Pro: typing, text scrolling and small window moves at 45 to 60 fps, full screen animations (overview, workspace switch, full screen video) at 15 to 30 fps. That is usable and not smooth. Phase 1 measures it first, and picks the default resolution from the result: Retina if a window drag holds 45 fps, otherwise point resolution (1440x900 class, scaled up by the view) with a "Sharp" toggle in the window's menu.

**The path to acceleration.**
- Virtualization.framework offers no 3D to Linux guests on macOS 27. The virtio-gpu configuration class has one property, `scanouts`, and at most one scanout. The WWDC26 session on the framework lists Metal work only for macOS guests. Nothing Tug can do changes this.
- libkrun has Venus (Vulkan in the guest, forwarded to the Mac's Vulkan driver). The Homebrew build on this Mac links MoltenVK. Stock, it is used for compute. For a desktop the guest needs OpenGL through Zink on top of Venus. UTM's notes for its Venus beta say desktop rendering in Vulkan does not work on MoltenVK. steamac does run a desktop and games this way, on KosmicKrisp (Vulkan 1.4 conformant on Metal since September 2026, needs macOS 26), but with patches to KosmicKrisp, guest Mesa (Zink and Venus) and the guest kernel. So it is possible today with a controlled guest, and unproven with a stock one.
- The framework with a custom virtio-gpu device (ezvm, RiftVM) gives OpenGL through virgl and ANGLE on macOS 27.
- So phase 6 is a spike with a hard gate, done on the shared VM where it helps app windows first. Tug controls that guest, which is exactly the case steamac proves. If it passes, GUI containers and machines get `/dev/dri/renderD128`, apps render on the Mac's GPU, and the compositor reads finished frames back through a mapping. That is the compromise WSLg shipped first ("vGPU interops with the Weston compositor through system memory"). True zero copy to the screen is possible later: the probe showed that Hypervisor.framework maps an `IOSurface`'s memory into a guest (`hv_vm_map` returned success).
- A GPU for desktop VMs needs Apple to add it, or a libkrun engine with steamac's patches and a Mesa the distro does not ship, or Tug's own virtio-gpu on the framework's custom device API. Phase 6 ends with a written choice between the last two. None of it is in this plan's first version.

### 2.5 How Tug's own features carry over

| Feature | Machines | App windows | Desktop VMs |
|---|---|---|---|
| Clock shift | Comes free: the machine has its own time namespace, so the existing kernel patch and `guest/agent/clock` code apply as they do to a container. `tug clock --machine dev -30d`. | No new work. An app in an ordinary container is moved by the existing `tug clock`, or starts shifted with the existing `tug.clock` label (`tug app run --clock` only sets that label). This is the licence check case. | Not in the first version, and not a reason for any choice here. See the note below. |
| Mac files | `/Users` at the same path, same ownership rules and file events as containers | Same as its machine or container. File dialogs see `/Users`. | A virtiofs share with tag `mac`. The guest tools mount it at `/Users`. Without them the user mounts it by hand. |
| `host.docker.internal` | Added to the machine's `/etc/hosts` by the agent | Same as its machine or container | Added by the guest tools, pointing at the NAT gateway |
| Ports | Listening ports forwarded to the Mac's localhost automatically | Same | The VM has its own address on the framework's NAT network. A later step can put it on the container VM's network (`vmnet_network_copy_serialization` exists for sharing one network across processes). |
| x86 | `--arch amd64` machine under FEX. Same known limits as x86 containers (Java, .NET). | Same as its machine or container | Rosetta, registered by the guest tools |
| Memory return | Shared VM, free page reporting as today. A running machine keeps the VM from idle stopping, like a running container. | A GUI session keeps the VM up. The compositor costs about 20 MB per session, estimated. | No return while open. Suspend to disk on close gives it all back. |

Clock and desktop VMs. The requirement is only that a VM never breaks when the Mac's clock changes. It cannot: Tug has no licence or time check, the guest reads the virtual RTC at boot and then keeps its own time, and the distro's NTP client corrects it after a resume. Phase 1 tests this. A shifted clock for a whole VM is optional and left out. If it is wanted later, both engines could offer it cheaply: on the framework, the optional guest tools set the guest clock and turn off NTP (about 3 h); on libkrun, an offset added to the emulated PL031 RTC at boot (a few lines in a patch), with NTP off in the guest. The per-container clock for ordinary containers stays exactly as it is.

### 2.6 User-facing shape

Commands, in the style of the existing CLI (plain verbs, `--json` on every list and info command, non-zero exit on wrong usage):

```
tug machine create <name> [--image ubuntu:24.04] [--arch arm64|amd64] [--clock <time>]
tug machine list [--json]
tug machine start | stop | delete <name>
tug machine shell <name> [-- <command>...]
tug machine info <name> [--json]
tug clock --machine <name> <time|reset>

tug app run [--machine <name> | --container <name> | --image <image>] [--clock <time>] -- <command>...
tug app list [--json]            apps found in machines and their Mac launchers
tug app windows [--json]         open sessions and windows, with size and scale
tug app stop <session>
docker run --label tug.gui=true ...        any container can show windows

tug vm create <name> --iso <path or URL> [--cpus 4] [--memory 4G] [--disk 64G]
tug vm list [--json]
tug vm open <name>               start or resume, and show the window
tug vm start <name> [--headless]
tug vm suspend | stop <name>     stop takes --force
tug vm delete <name>
tug vm info <name> [--json]
```

Settings added to `~/.tug/config.json`: `"appKeys": "mac"`, `"appSound": true`. Per VM settings live in `~/.tug/vms/<name>/config.json`.

How apps get launched, and what others do:
- WSLg scans the distro's `.desktop` files and creates Start Menu links. Crostini reads `.desktop` files through a daemon in the container and adds launcher entries. Parallels wrote stub `.app` bundles into `~/Applications (Parallels)`.
- Tug does the Parallels thing with the WSLg source of truth. The agent watches `/usr/share/applications` and the flatpak and snap export folders in each machine. For each visible entry `tugd` writes `~/Applications/Tug Apps/<Name>.app`: an `Info.plist` with the name and a bundle id of `dev.tug.app.<machine>.<desktop id>`, an icon converted from the entry's icon, and a clone of the `tugapp` binary as its executable (an APFS clone, so no disk cost), ad hoc signed. Removing the package removes the shim.
- Starting a shim starts the VM and the machine if needed, runs the entry's `Exec` line in a new GUI session, and hosts that session's windows under the shim's Dock icon.
- A GUI program started from `tug machine shell`, or a labelled container, has no shim to start it. The agent tells `tugd` a session wants a host, and `tugd` opens a generic host (`Tug Linux App.app`), or the matching shim if one exists for the app id.

Where it shows in the Tug GUI: a **Machines** section in the sidebar listing machines and VMs with state, clock, memory and actions (Shell, Open, Suspend, Stop, Delete, Set clock). A machine's detail lists its apps with a Launch button. VM windows and app windows are their own processes beside the main app, so they keep running when the main window closes, and the menu bar item lists running VMs and app sessions.

## 3. Architecture

### 3.1 Desktop VM

```
Mac                                                    Guest (stock distro, own kernel)
+-----------------------------------------------+      +--------------------------------+
| Tug VM.app  (tugvm, one process per VM)       |      |  GNOME / KDE / Xfce on KMS     |
|                                               |      |  Mesa llvmpipe                 |
|  NSWindow                                     |      |                                |
|   VZVirtualMachineView  <---- virtio-gpu 2D scanout ----  virtio_gpu DRM driver       |
|     keyboard, pointer   ----- USB HID ------------------> evdev                       |
|  VZVirtioSoundDevice    <---- virtio-snd ---------------  PipeWire / ALSA             |
|  SPICE agent port       <---- virtio-console ---------->  spice-vdagent (clipboard)   |
|  VZNATNetwork           <---- virtio-net -------------->  eth0                        |
|  virtiofs "mac", Rosetta share ---- virtio-fs --------->  /Users, binfmt (guest tools)|
|  VZVirtioSocket         <---- vsock port 1024 --------->  tug-guest (optional tools:  |
|                                                        |   mounts, hosts, Rosetta)    |
|  ~/.tug/vms/<name>/ control.sock  config.json          +--------------------------------+
|     disk.img  efi-vars  machine-id  state.vzsave |
+-----------------------------------------------+
        ^ control.sock
   tug vm ...   and   Tug.app (Machines section)
```

### 3.2 Machines and app windows

```
Mac                                                         Shared Tug VM (libkrun, Tug kernel)
+--------------------------------+                          +------------------------------------------------+
| tugd (launchd agent)           |-- vsock 1024 agent.sock --> tug-agent (PID 1 child)                       |
|  boots VM, ports, clock, idle  |   control, shell PTY,    |   machines: runc bundles on the data disk      |
|  GuiSessions: starts hosts     |   machine and app events |   gui: starts a compositor per session         |
|  AppShims: writes .app shims   |                          |                                                |
|  Sound: AVAudioEngine  <------- vsock 1026 audio.sock ------- pulseaudio (one, VM root fs)                 |
+--------------------------------+                          |        ^ /run/tug/pulse/native                 |
                                                            |        |                                       |
+--------------------------------+                          |  tug-compositor (one per app session)          |
| GIMP.app  (tugapp, per app)    |                          |   Smithay: xdg-shell, seat, data device,       |
|  SessionConnection  <========== vsock 1025 gui.sock ========   shm, viewporter, fractional scale            |
|   window metadata, input (JSON)|   one connection per     |   Xwayland + X11 bridge                        |
|   pixels: damage rects, LZ4    |   session                |        ^ /run/tug/gui/<session>/wayland-0      |
|  WindowHost: NSWindow per      |                          |        |   and /tmp/.X11-unix/X<n>             |
|   toplevel, child window per   |   phase 5: pixels move   |  +-----+--------------------------------+      |
|   popup, IOSurface layers      |   to shared memory       |  | machine "dev" (systemd, own time ns)  |      |
|  Input, Clipboard, FramePacer  |                          |  |   or a Docker container, tug.gui=true |      |
+--------------------------------+                          |  |   gimp  -> Wayland / X11 / Pulse socket|     |
                                                            |  +---------------------------------------+      |
 ~/Applications/Tug Apps/GIMP.app  (shim: plist, icon,      |  /Users (virtiofs), FEX, clock patch as today  |
   clone of tugapp)                                         +------------------------------------------------+
```

### 3.3 The window protocol (version 1)

One vsock connection per session. Each message has a 12 byte little-endian header: `u32 length`, `u16 type`, `u16 flags`, `u32 surface`. Metadata payloads are JSON, pixel payloads are binary. The host always closes the connection first, because libkrun spins a core for 5 s when the guest closes first.

Guest to host: `hello`, `toplevel` (id, parent, title, app id, geometry, min and max size, decoration mode), `popup` (id, parent, x, y, width, height, grab), `update` (title, states), `remove`, `frame` (buffer size, scale, damage rectangles, encoding raw or LZ4, bytes), `cursor` (named shape or image), `move_request`, `resize_request` (edges), `state_request` (maximise, fullscreen, minimise), `clipboard_offer` (MIME types), `clipboard_data`.

Host to guest: `hello` (protocol version, scale, xkb layout, screen size), `configure` (id, width, height, states), `close`, `focus`, `pointer_motion`, `pointer_button`, `pointer_axis` (pixel deltas, discrete steps, momentum phase), `key` (evdev code, state), `modifiers`, `frame_done`, `output` (scale, usable area in window coordinates, for popup placement), `popup_dismiss`, `clipboard_offer`, `clipboard_request`, `clipboard_data`.

Throughput check on paper: Tug's vsock path measured 6.8 to 9.2 Gbit/s Mac to container (`bench/phase3.md`), about 0.85 to 1.15 GB/s. A full 2880x1800 frame is 20.7 MB, so raw full frames top out near 41 to 55 per second and burn a core on each side. A typical window (1200x800 points at scale 2) is 15.4 MB. So version 1 must send only damage and compress it. Typed text, cursor blink and hover change a few hundred kilobytes a frame. Scrolling changes most of a window but compresses 5 to 20 times with LZ4. Full window video compresses poorly and will cost 2 to 3 cores at 60 fps until phase 5 moves pixels to shared memory.

## 4. Phases

Effort is in agent-hours of building, with testing on top at about a third of that. Phases 1 and 2 touch different files and can run at the same time.

### Phase 0: spikes (8 h)

Goal: replace every estimate this plan builds on with a number, before any feature code.

Deliverables, each a short note with raw output in `bench/linux-gui-spikes.md`:
1. **Software desktop at Retina.** Boot Ubuntu 26.04 desktop arm64 (or Fedora 44 Workstation) in a throwaway framework VM with 6 CPUs, 4 GiB and a 2880x1800 scanout. Measure fps for a window drag, the overview animation and a 1080p video, with `MUTTER_DEBUG=fps`-style counters or a screen recording frame count. Repeat at 1440x900. Record host CPU.
2. **wprs builds and runs in Tug's guest.** Build `wprsd` and `xwayland-xdg-shell` static for aarch64 in a container, run `wprsd` in the Tug VM, start `foot` and `xterm` against it from a container, and confirm with `wprsc` in a second container (against a headless Weston) that both windows arrive.
3. **Quality reference.** Install Cocoa-Way and waypipe (needs the user's OK for the installs), run `foot`, Firefox and GIMP from a Tug container, and write down what feels good and bad: resize, popups, typing delay, HiDPI. This is the bar the Tug host must reach. Nothing from it is copied or shipped.
4. **Suspend and resume.** In the VM from item 1, save state, quit the process, restore. Record times and whether the display, sound, clipboard and network come back.
5. **Machine boot.** Run an `ubuntu:24.04` plus systemd root filesystem under `runc` by hand in the Tug VM with the namespace set from 2.2. Confirm `systemctl is-system-running` reaches `running` or `degraded` with only expected failures, and list the kernel options systemd complains about.

Gate: items 1, 2 and 5 work. If item 2 fails (wprs does not build on musl or does not run), fall back to writing the compositor from Smithay's `smallvil` example and add 20 h to phase 3. If item 5 shows a missing kernel option, add it to `guest/kernel/tug.fragment` in phase 2.

Risk: none for the product. This phase only spends time.

### Phase 1: desktop VMs (20 h)

Goal: `tug vm create`, `tug vm open`, a working stock desktop in a Mac window, suspended on close.

Deliverables and files:
- New SwiftPM target `tugvm` in `Sources/tugvm/`:
  - `main.swift`: `NSApplication` set up by hand, one VM per process, name from the arguments.
  - `VMConfiguration.swift`: builds the `VZVirtualMachineConfiguration` from `~/.tug/vms/<name>/config.json` (EFI loader and variable store, generic platform with a saved machine identifier, virtio block disk, optional ISO as a USB mass storage device, virtio-gpu scanout sized to the window, USB keyboard, screen coordinate pointer, virtio sound out and in, SPICE agent port, entropy, balloon, vsock, NAT network with a saved MAC address, virtiofs share `mac` for `/Users/<user>`, Rosetta share when available).
  - `VMWindow.swift`: the window with `VZVirtualMachineView`, `automaticallyReconfiguresDisplay` on, `capturesSystemKeys` as a menu toggle, full screen, a "Sharp / Smooth" resolution toggle.
  - `VMLifecycle.swift`: start, resume from `state.vzsave` if present, suspend on window close (pause, save, exit), stop (request stop, then force after 15 s), delete of the state file after a successful restore.
  - `VMControl.swift`: a unix socket `~/.tug/vms/<name>/control.sock` answering `info`, `suspend`, `stop`, `show` as JSON lines.
- `Sources/TugCore/VMStore.swift`: the on-disk layout, create (sparse disk with `truncate`), list, delete.
- `Sources/tug/VirtualMachines.swift`: the `tug vm` commands. `create` downloads the ISO when given a URL and checks a `--sha256` if given. `open` launches the helper with `open -n`.
- `build.sh`: package `build/tug/Tug VM.app` (plist, icon, `tugvm`), sign with `tugd.entitlements` (it already has `com.apple.security.virtualization`).
- `Tests/tugvmTests/VMConfigurationTests.swift`: a stored config becomes a configuration that passes `validate()` and `validateSaveRestoreSupport()`.
- README section "Desktop VMs".

Kernel, guest packages, patches: none. The guest is the distro's own.

Test gate (a tester can run all of these; screenshots with `screencapture -l <window id>`):
1. `tug vm create t1 --iso <Ubuntu 26.04 desktop arm64 ISO>` then `tug vm open t1`: the installer's first screen is visible within 60 s. Screenshot is not blank.
2. Install to disk, reboot without the ISO, reach the desktop.
3. Resize the window by dragging: the guest resolution follows within 1 s, text stays sharp (screenshot at 2x shows 1 guest pixel per screen pixel in Sharp mode).
4. Clipboard: copy text on the Mac, paste in the guest terminal, and the reverse. Both match exactly, including a non-ASCII line.
5. Sound: `speaker-test -t sine -l 1` in the guest is audible, no underrun messages.
6. Frame rate, measured as in phase 0 item 1, is not below the phase 0 numbers.
7. Close the window: the process exits within 10 s, `tug vm list` shows `suspended`, no `com.apple.Virtualization.VirtualMachine` process remains. `tug vm open t1` shows the same desktop, with the same open terminal, within 5 s.
8. `tug vm stop t1`, `tug vm delete t1`: the folder is gone.
9. Second distro: Fedora 44 Workstation reaches its desktop.
10. `kill -9` of the helper while running: the next `tug vm open` boots cleanly (cold boot, journal recovery) and Tug reports that the VM was not shut down.
11. Clock safety: suspend the VM, wait 10 minutes, resume. The VM runs, and its clock is right again within 60 s through the distro's NTP client. Manual check for the user, since it changes the Mac: set the Mac's clock a month ahead while the VM runs and while it is suspended. The VM keeps running, resumes, and `tug vm` commands work. Set it back.

Out of scope here: guest tools (phase 4), a shifted clock for a VM, shared network with containers, unattended installs, snapshots, Windows or macOS guests, USB passthrough, GPU.

Main risk: suspend and resume turns out unreliable with sound or virtiofs attached. Fallback: on close, keep the VM running headless and paused (zero CPU, memory stays), with "Suspend" disabled and the reason shown, and "Stop" as the way to free memory.

### Phase 2: machines, headless (30 h)

Goal: `tug machine create`, `shell`, `stop`, with clock, files, ports and x86.

Deliverables and files:
- `guest/machines/`: `debian.Dockerfile` (Debian and Ubuntu), `fedora.Dockerfile`, `alpine.Dockerfile`, `arch.Dockerfile`. Each adds the init system, dbus, sudo, locales, a user named after the Mac user with uid 1000 and passwordless sudo, masks the units that fight a shared kernel and network (`systemd-networkd`, `systemd-resolved`, `systemd-udevd`, `systemd-timesyncd`, getty units), and writes `/etc/profile.d/tug.sh`. Copied into the root filesystem under `/usr/lib/tug/machines`.
- Guest agent, new package `guest/agent/machines`: `create.go` (docker build, create, export to `/var/lib/tug/machines/<name>/rootfs`, remove the build container), `bundle.go` (writes the runc `config.json`: namespaces from 2.2, capabilities without `CAP_NET_ADMIN` and `CAP_SYS_MODULE` and `CAP_SYS_TIME`, cgroup v2 delegation, `/Users` bind, `/etc/hosts` and `/etc/resolv.conf` from the VM, the FEX or QEMU setup for amd64 reused from `guest/agent/x86`, the time namespace and offset reused from `guest/agent/clock`), `run.go` (start, stop with `SIGRTMIN+3` then kill after 10 s, state file, restart of machines marked running when the VM boots), `shell.go` (runc exec with a PTY, relayed over the vsock connection with resize messages), `ports.go` (finds the machine's listening TCP and UDP sockets through sock_diag and asks for forwards through the existing ports channel).
- `guest/agent/cmd/tug-agent/main.go`: new request words `machine create|list|start|stop|delete|info|shell|clock`.
- `Sources/tugd`: `Machines.swift` (control server commands, passes through to the agent, counts running machines for `IdleStop`), `ControlServer.swift` routes.
- `Sources/tug/Machines.swift`: the commands. `shell` puts the terminal in raw mode, forwards window size changes, starts in the same directory when it is under `/Users`.
- `Sources/tug/ClockChange.swift`: `--machine`. This reuses the container clock code. If it turns out to need more than a target lookup, leave it out of this phase.
- `StatusReport`: machines in `tug status` and its JSON.
- Tests: `guest/agent/machines/bundle_test.go` (the generated bundle for arm64, amd64 and a clock offset has the right namespaces, mounts and capabilities).

Kernel config: expected none (the checked options systemd needs are on: `AUTOFS_FS`, `FHANDLE`, `TMPFS_XATTR`, `TMPFS_POSIX_ACL`, `CGROUP_PIDS`, `BPF_SYSCALL`, `USER_NS`). Add whatever phase 0 item 5 found.

Test gate:
1. `tug machine create m1` (Ubuntu 24.04) finishes, `tug machine shell m1 -- systemctl is-system-running` prints `running` or `degraded` with only the masked units failed.
2. Second start of a stopped machine to a shell prompt: under 1 s.
3. `tug machine shell m1 -- sudo apt-get install -y htop` works, survives `tug stop` and `tug start`, and survives `docker system prune -af --volumes`.
4. `tug clock --machine m1 -30d`: `date` in the machine is 30 days back, `date` in a container and on the Mac is not. `reset` returns it.
5. `ls /Users/<user>` in the machine matches the Mac. A file made in the machine belongs to the Mac user on the Mac. `inotifywait` in the machine sees a Mac side edit.
6. `python3 -m http.server 8123` in the machine answers `curl localhost:8123` on the Mac within 2 s of starting. A container published with `-p 5432:5432` is reachable at `localhost:5432` from the machine. `getent hosts host.docker.internal` resolves.
7. `tug machine create m2 --arch amd64`: `uname -m` prints `x86_64`, `apt-get install -y curl` works.
8. Memory: with m1 idle for 5 minutes, `tugd` memory is within 150 MB of the same VM with no machine.
9. With one machine running, the VM does not idle stop. After `tug machine stop m1` it does.
10. Fedora, Alpine and Arch each reach a shell.
11. The existing suites still pass: `bench/scripts/tug/fresh.sh` and the clock tests.

Out of scope: SSH server and `ssh` config, machine export and import, nested Docker inside a machine, snap packages, a private network per machine, renaming.

Main risk: systemd in a shared network namespace without `CAP_NET_ADMIN` breaks a package the user needs (a VPN client, Docker in the machine). Fallback: an opt-in `--private-network` that gives the machine a veth on Docker's default bridge and the capability. Add 8 h if needed.

### Phase 3: app windows, first version (85 h)

Goal: a GUI program in a machine or container opens as Mac windows that feel right for daily use: sharp, 60 fps for normal UI, correct popups, clipboard text, software rendering.

Deliverables and files:

Guest:
- `guest/compositor/` (new Rust crate, `tug-compositor`): started from wprs's server half (`src/server`, `src/compositor_utils.rs`, `src/xwayland_xdg_shell`), with `NOTICE` and licence kept. Its rkyv serialization and client half are removed and replaced by `wire.rs` (the protocol in 3.3) and `transport.rs` (vsock listener handed over by the agent, damage tracking per surface, LZ4 with `lz4_flex`). Protocols served: `wl_compositor`, `wl_subcompositor`, `wl_shm`, `xdg_wm_base`, `xdg_decoration`, `wl_seat` (pointer, keyboard), `wl_data_device_manager`, `wp_viewporter`, `wp_fractional_scale_v1`, `xdg_output`, `wp_cursor_shape_v1`, `xdg_activation_v1`. Subsurfaces are flattened into their toplevel's frame in the guest. The session survives a host disconnect for 30 s so a crashed host can reattach.
- `guest/compositor/build.sh`: builds static aarch64 binaries in a container, like `guest/fex/build.sh`. Added to `guest/build.sh`.
- `guest/rootfs/packages`: `xwayland`, `xkeyboard-config`, `libxkbcommon`, `xauth`. Expected growth 30 to 40 MB.
- Guest agent, new package `guest/agent/gui`: `sessions.go` (creates `/run/tug/gui/<session>/`, starts the compositor and Xwayland, stops them when the last client leaves or the host asks), `env.go` (the environment for GUI programs: sockets, `GDK_BACKEND=wayland,x11`, `QT_QPA_PLATFORM=wayland;xcb`, `GSK_RENDERER=cairo`, `QT_QUICK_BACKEND=software`, `MOZ_ENABLE_WAYLAND=1`, `ELECTRON_OZONE_PLATFORM_HINT=auto`, `GDK_SCALE` and `XCURSOR_SIZE` for X11 at scale 2), `launch.go` (runs a command in a machine or a container with that environment, or creates a container from an image for `--image`).
- `guest/agent/cmd/tug-runc/main.go`: for label `tug.gui=true`, ask the agent for a session, add the socket mounts and the environment to the bundle.
- `guest/agent/machines/bundle.go`: mount `/run/tug/gui` into machines, default session socket activated on first connect.

Mac:
- `Sources/tugd/Machine.swift`: `krun_add_vsock_port2(context, 1025, Paths.guiSocket.path, true)`. `Sources/TugCore/Paths.swift`: `guiSocket`.
- `Sources/tugd/GuiSessions.swift`: learns of sessions from the agent's event stream, opens a host for sessions that have none, counts sessions for `IdleStop`, answers `app run`, `app windows`, `app stop` on the control socket.
- New SwiftPM target `tugapp` in `Sources/tugapp/`:
  - `main.swift`, `AppMenu.swift` (app name from the session, Edit menu, Window menu, Quit closes every toplevel then the session).
  - `SessionConnection.swift` (socket, framing, reconnect), `Wire.swift` (`Codable` messages, shared by tests).
  - `WindowHost.swift` (one `NSWindow` per toplevel: titled when the app accepts server decorations, borderless and cropped to window geometry when it draws its own; one borderless child `NSPanel` per popup; maximise, minimise, full screen and close mapped both ways; live resize sends throttled `configure` and keeps the old frame pinned top-left until the new one arrives).
  - `SurfaceView.swift` (a layer backed by two `IOSurface` buffers, damage decoded straight into the back buffer, swap on frame end, `contentsScale` from the buffer scale).
  - `FramePacer.swift` (display link per screen, `frame_done` only to windows that are visible and have committed).
  - `Input.swift` (pointer, buttons, scroll with pixel and discrete deltas and momentum, focus), `KeyCodes.swift` (macOS virtual key to evdev table, `appKeys` mapping), `KeyboardLayout.swift` (input source id to xkb layout and variant, falls back to `us`).
  - `Clipboard.swift` (text both ways through `NSPasteboard`, watched by change count while a window has focus), `Cursors.swift` (named shapes to `NSCursor`, images to a custom cursor).
  - `Debug.swift`: with `--debug-socket`, a unix socket that lists windows with their `CGWindowID`, size and scale, injects key and pointer events into the session, and reports frames presented per second and key to frame delay. The tests drive this.
- `Sources/tug/Apps.swift`: `tug app run | windows | stop`.
- `build.sh`: package `Tug Linux App.app` (generic host).
- Tests: `Tests/tugappTests/WireTests.swift` (round trip of every message against fixtures produced by the Rust side), `KeyCodesTests.swift` (the `appKeys` mapping for Cmd+C, Ctrl+C, Option and dead keys), Rust tests for damage tracking and the positioner constraint with a host usable area.
- `trial/gui/Dockerfile`: the test image `tug-gui-test` (Debian 13 with foot, gtk4-demo, Qt 6 widgets examples, xterm, Firefox ESR, VS Code arm64, glxgears, a small `tug-gui-bench` client that animates a full window and prints its frame times).

Kernel config: none in this phase (no DRM, no input devices, no sound card are needed, everything goes over vsock). Patches to libkrun or the kernel: none.

Test gate. Automated checks use `tug app windows --json`, the debug socket and `screencapture -l`:
1. `tug app run --image tug-gui-test -- foot`: a window appears within 2 s of a warm VM. Screenshot shows text, 2 device pixels per point (measure a known glyph).
2. Typing: inject 200 key presses, the terminal echoes all of them in order. Key to frame delay median at most 35 ms and 95th percentile at most 60 ms.
3. Frame rate: `tug-gui-bench` at 1200x800 points, full window damage of compressible content: at least 55 frames presented per second for 30 s, host process under 60% of a core, guest compositor under 60%. With small damage (a 200x200 square): 60 fps and under 10% each. An idle window costs 0 frames and under 1% CPU on both sides.
4. Resize: drag from 800x600 to 1600x1000 over 2 s. The final content matches the final size exactly, no stale region, and at least 20 size updates were applied during the drag.
5. Popups: open gtk4-demo's menus and a combo box near the right and bottom screen edges. Each popup screenshot lies fully on screen, and a click on an item triggers it. A click outside dismisses.
6. Clipboard: text with non-ASCII characters from Mac to a Linux app and back, exact match.
7. Apps, each must open, accept typing and close cleanly: foot (terminal), Firefox (load a local HTML file, scroll it), VS Code (Electron: open a file under `/Users`, edit, save, the Mac sees the change), gtk4-demo (GTK), a Qt widgets example (Qt), xterm (X11 only, sharp at scale 2), glxgears (OpenGL on llvmpipe, at least 60 fps at its default size).
8. A JetBrains IDE (IntelliJ IDEA Community from its tarball, in a machine): opens a project, the editor accepts typing, a dialog and a popup menu place correctly. Listed as a manual check because of the download size.
9. Multiple windows: Firefox with two windows shows two Mac windows under one Dock icon, each closes on its own.
10. `tug app run --clock -30d --image tug-gui-test -- foot -e date`: the date shown is 30 days back.
11. `docker run --rm --label tug.gui=true tug-gui-test foot` opens a window with no other setup.
12. Host crash: `kill -9` the host process, start it again within 30 s, the same windows return with their content.
13. With no GUI session the VM idle stops as before. `fresh.sh` and the clock tests still pass. Idle VM memory without sessions is unchanged (within 20 MB).
14. Manual feel checks for the user, with a real keyboard and trackpad: momentum scrolling in Firefox, Cmd+C and Cmd+V in an editor, Ctrl+C in the terminal, window drag by a GNOME header bar, Mission Control and Cmd+Tab show each Linux app as its own app.

Out of scope here: launcher shims, sound, images on the clipboard, Mac input methods, drag and drop from Finder, GPU, shared memory transport, touch and tablet, screen sharing portals, system tray icons, notifications, multiple GUI sessions sharing a clipboard directly (they share it through the Mac).

Main risk: the long tail of window behaviour (focus, popup grabs, resize, key mapping) makes it feel off even when every test passes. Mitigations: the phase 0 reference session defines the bar, the manual list in item 14 is part of the gate, and wprs's handling of the hard cases is kept, not rewritten. Fallback if the fork fights back: a smaller compositor from Smithay's `smallvil` and xwayland-satellite for X11 (add 20 h).

### Phase 4: launchers, sound, and the rest of the integration (40 h)

Goal: Linux apps are found and started like Mac apps, and make sound. Desktop VMs get the optional guest tools.

Deliverables and files:
- `guest/agent/gui/desktop.go`: watches `.desktop` files in each machine (`/usr/share/applications`, `~/.local/share/applications`, flatpak and snap export folders), parses name, `Exec`, icon, `NoDisplay`, `StartupWMClass`, finds the icon file, and streams the list to `tugd`.
- `Sources/tugd/AppShims.swift`: writes and removes `~/Applications/Tug Apps/<Name>.app` as described in 2.6, converts PNG and SVG icons to `.icns`, clones `tugapp`, signs ad hoc. `tugapp` reads its own bundle's `TugMachine` and `TugDesktopID` keys and starts that app. `tug app list`.
- Sound: `guest/rootfs/packages` adds `pulseaudio` and `pulseaudio-utils`. `guest/rootfs/files/etc/tug/pulse.pa` (unix socket at `/run/tug/pulse/native`, a pipe sink, suspend when idle). `guest/agent/gui/audio.go` relays the sink to vsock port 1026. `Sources/tugd/Sound.swift` plays it with `AVAudioEngine` and stops the engine after 5 s of silence. `Machine.swift` adds the port.
- Clipboard images (PNG both ways) and `text/html`, `text/uri-list`.
- Drag and drop of files from Finder into a Linux window as `text/uri-list` when the path is under `/Users`.
- Mac input methods: `NSTextInputClient` in `SurfaceView`, `zwp_text_input_v3` in the compositor, `text_commit` and `text_preedit` messages.
- Notifications: `org.freedesktop.Notifications` on the session bus, served by the compositor, shown through `UNUserNotificationCenter` from the host.
- Guest tools for desktop VMs: `guest/vmtools/` (static Go binary `tug-guest` and a systemd unit, for arm64): talks to `tugvm` over vsock, mounts the `mac` share at `/Users/<user>`, writes `host.docker.internal`, and registers Rosetta with binfmt_misc. `tugvm` shares an install folder as a second virtiofs tag. No clock control (see 2.5).

Kernel config: none.

Test gate:
1. `sudo apt-get install -y gimp` in a machine: `GIMP.app` exists in `~/Applications/Tug Apps` within 5 s with the right icon. `mdfind` finds it. `open -a GIMP` opens a GIMP window under a Dock icon named GIMP. `apt-get remove` deletes the shim.
2. Starting the shim with the VM stopped opens the window within 4 s.
3. Sound: `paplay` of a 1 kHz tone in a GUI container is audible. An automated check records `tugd`'s output through an `AVAudioEngine` tap in a test mode and finds the 1 kHz peak. Delay under 100 ms. With no sound for 5 s the engine is stopped (`tugd` back under 1% CPU).
4. A YouTube-class test: a local 1080p video with sound in Firefox stays in sync within 100 ms by eye, and does not drop below 24 fps in a 1280x720 point window.
5. Copy an image from Preview, paste into GIMP, pixel equal. The reverse.
6. Drag a file from Finder onto gedit: it opens.
7. With the Mac's Japanese or Pinyin input method, composed text arrives in gedit and in foot.
8. `notify-send hello` shows a Mac notification.
9. Guest tools in the phase 1 VM: after install, `/Users/<user>` is mounted, `host.docker.internal` resolves, and an x86-64 binary runs (`file` says x86-64, it prints its output).

Out of scope: microphone, per-app volume, camera, printing, tray icons, global menus.

Main risk: the launcher shims hit Gatekeeper or LaunchServices caching problems (stale icons, "app is damaged"). Fallback: shims whose executable is a two line shell script that runs the generic host with arguments, which needs no per-shim signature. The Dock icon then shows the generic host's name for script-launched apps on some macOS versions, so try clones first.

### Phase 5: pixels through shared memory (24 h)

Goal: full window video and fast scrolling at 60 fps without burning cores, by not sending pixels through vsock.

Step one is a spike that picks one of two routes:
- **Route A, virtio-fs DAX.** The pinned libkrun already serves DAX mappings on macOS (`krun_add_virtiofs2` with a window size, `setupmapping` in the macOS passthrough), and Tug's kernel has `CONFIG_FUSE_DAX=y`. Add a small share `frames` backed by `~/.tug/run/frames` with a 1 GiB window, mounted with `dax=always`. The compositor keeps each surface's buffers as files there and maps them. The host maps the same files. Frame messages then carry only damage rectangles. WSLg's shared memory mode works this way. Unknown: whether macOS writes the dirty pages to the SSD continuously. The spike measures disk writes with `fs_usage` and `iostat` during 10 minutes of video.
- **Route B, memory windows backed by `IOSurface`.** A libkrun patch adds a tiny device (or a virtio-fs special file) whose shared memory window is backed by memory `tugd` supplies. The probe showed `hv_vm_map` accepts `IOSurface` memory. The host process receives the surface by Mach port and puts it on the layer directly. No copy anywhere and no disk. More code: a libkrun patch of about 300 lines, a callback API, and passing surfaces from `tugd` to the host process.

Pick A if disk writes stay under 1 MB/s during video. Otherwise B.

Deliverables: `transport.rs` and `SurfaceView.swift` gain the second transport behind the same interface, chosen in `hello`. Route A: `Machine.swift` adds the share, `guest/rootfs/files/etc/tug/boot` mounts it. Route B: `vendor/libkrun/patches/0015-memory-window-from-the-host.patch`, `Sources/tugd/FrameMemory.swift`.

Test gate: the phase 3 frame rate test with incompressible full window content (video) at 1200x800 points holds 58 fps with the host under 25% of a core and the compositor under 25%. A 2880x1800 window holds 55 fps. All phase 3 gate items still pass with the new transport. Falling back to vsock when the share is missing works. Idle VM memory unchanged.

Out of scope: zero copy from a GPU buffer (phase 6).

Main risk: mapping churn or stale pages through DAX under Tug's virtio-fs patches. Fallback: route B, or stay on vsock and accept the CPU cost for video.

### Phase 6: GPU acceleration (spike 12 h, then 40 to 80 h if it passes)

Goal: Vulkan and OpenGL apps in app windows render on the Mac's GPU.

Start by reading steamac's `host/libkrun/patches` (same libkrun commit as Tug), its Mesa and KosmicKrisp patches and its `manual/architecture.md`, and wayvian's buffer handoff. They are Apache-2.0 and MIT, so patches can be taken with their notices. List which libkrun patches stand alone and which need steamac's virglrenderer fork.

Spike, with what is already on the Mac (the Homebrew libkrun 1.19.8 links MoltenVK and has the GPU device; no Tug build changes yet):
1. Build a kernel variant with `guest/kernel/gpu.fragment`: `CONFIG_DRM=y`, `CONFIG_DRM_VIRTIO_GPU=y`, `CONFIG_DRM_VIRTIO_GPU_KMS=n`, `CONFIG_UDMABUF=y`, `CONFIG_SYNC_FILE=y`.
2. Boot it with a small test launcher linked against the Homebrew libkrun, with Venus on (`krun_set_gpu_options2` with `VIRGLRENDERER_VENUS | VIRGLRENDERER_NO_VIRGL`).
3. In a Debian container with current Mesa: `vulkaninfo` lists the Venus device, `vkcube` and `vkmark` run offscreen, then OpenGL through Zink (`MESA_LOADER_DRIVER_OVERRIDE=zink glmark2-es2-wayland` against the phase 3 compositor with dmabuf off, so it reads back).
4. Repeat with KosmicKrisp as the host Vulkan driver in place of MoltenVK, and with steamac's Mesa patches in the guest image if stock Mesa fails.
5. Desktop VM question, on paper plus one boot: can a stock Fedora or Ubuntu desktop get acceleration on libkrun with steamac's patches and no guest Mesa change? If not, compare against the framework plus a custom virtio-gpu device (ezvm's design) and write down which one a second desktop engine would use, or that neither is worth it yet.

Gate to continue: Vulkan works, Zink runs GTK4's GL renderer and Chromium's GPU process without errors, `vkmark` is at least 5 times llvmpipe, and `tugd` idle memory and CPU with the GPU device on and unused are within 50 MB and 0.2% of today. If Zink fails on both host drivers, stop: ship Vulkan only for apps that use it directly, or nothing, and write down what failed.

If it passes, deliverables: `vendor/libkrun/build.sh` builds with the GPU feature and links virglrenderer and KosmicKrisp (staying on the pin with the needed steamac patches added to Tug's 14, which avoids porting `Machine.swift` to upstream's new API), a config key `"gpu": false` by default, `tug-runc` adds `/dev/dri/renderD128` to GUI containers and machines, the compositor gains `linux-dmabuf` and reads client buffers back through a mapping into the phase 5 transport. Later, zero copy: a libkrun patch that backs blob resources with `IOSurface`.

Test gate: `glxgears`-class and `glmark2` scores at least 5 times phase 3's, a WebGL demo in Firefox at 60 fps, a game-class test (SuperTuxKart at 1280x720) at 30 fps or more, all phase 3 items pass with `"gpu": true`, and with `"gpu": false` nothing changes from before.

Main risk: this may simply not work well on macOS today. That is why it is last and gated, and why nothing before it depends on it.

### Phase 7: the Tug app (12 h, after the real GUI exists)

Goal: machines, VMs and Linux apps are managed from the Tug window and menu bar.

Deliverables: `Engine` gains `machines`, `virtualMachines` and `apps` (from `tug machine list --json`, `tug vm list --json`, `tug app list --json` or the same control socket calls). A **Machines** sidebar section with a list and detail views (state, clock control reused from containers, apps with Launch, Shell opens Terminal with `tug machine shell`). A "New machine" sheet (image, architecture) and a "New VM" sheet (ISO file or URL, CPUs, memory, disk). The menu bar item lists running VMs and app sessions. `Tug VM.app`, `Tug Linux App.app` and `tugapp` are bundled inside `Tug.app/Contents/Helpers`.

Test gate: every CLI action from phases 1, 2 and 4 has a working control, states update within 2 s of a change made from the CLI, and the stub engine has matching scenarios.

## 5. What the user must decide before execution

1. **Two kinds, two names.** Machines (`tug machine`, shared kernel, instant, all Tug features) and VMs (`tug vm`, real VM with a desktop). Recommendation: yes to both, with those names. The alternative, one noun with a `--vm` flag, hides a difference the user will feel.
2. **Software rendering in the first version.** Desktop VMs will likely not be smooth in full screen animations at Retina size. Apple gives Linux guests no GPU, and the two ways around that (libkrun with steamac's patches, or a custom virtio-gpu device on macOS 27) are each weeks of work with open questions for stock distros. Recommendation: accept it, ship the framework VM, and let phase 6 decide on an accelerated engine.
3. **Order.** Recommendation: phase 0, then phases 1 and 2 side by side, then 3, 4, 5, 6. If only one feature can come first, desktop VMs are the fast win (about 20 h), app windows are the bigger one (phases 2 to 4, about 155 h).
4. **Cmd acts as Ctrl in Linux app windows by default** (`"appKeys": "mac"`). Recommendation: yes.
5. **Rosetta in desktop VMs.** It is Apple's supported use. Recommendation: on by default when the guest tools are installed.
6. **Installing Cocoa-Way and waypipe for the phase 0 reference session.** They are GPL and would only be run for comparison, never shipped. Recommendation: allow it, remove them after.

## 6. Not in the first version

- GPU acceleration anywhere (phase 6 decides).
- Windows, macOS or BSD guests. Snapshots, clones, unattended installs.
- A desktop environment inside a machine as a supported feature.
- SSH access to machines, machine export and import, Docker inside a machine, snap packages.
- Microphone, camera, USB devices, printing.
- System tray icons, global menus, screen sharing from Linux apps.
- Desktop VMs on the same network as containers.
- A shifted clock for a desktop VM, whole or per app (optional, cheap to add later, see 2.5).
- Shipping to other people: launcher shims and helpers are ad hoc signed, which works on the Mac that made them.

## 7. How this fits with the GUI app work

The user's order stays: stability, then agent friendliness (`--json`, exit codes), then the GUI, then this. Nothing here needs the GUI to exist: the VM window, the app host and the generic host are their own small executables built by `build.sh`, and every action is a CLI command with JSON output first. The GUI then adds one sidebar section and three lists on top of that JSON (phase 7), the same way it sits on Docker for containers. The only things to keep in mind while the GUI is built: leave room in the sidebar for Machines, keep `Engine` open to new resource kinds, and bundle helpers under `Contents/Helpers` so one signed app carries them. A signed app bundle may also unlock direct access to the VM's network address (noted in phase 3 of `PLAN.md`), which would help port speed and is unrelated to this plan.

## 8. Verified facts

All checked on 2026-12-06 on this Mac unless noted.

| Fact | Source | How verified |
|---|---|---|
| The pinned libkrun (c4d283c, v1.19.8) has a display back end API with frame callbacks (`alloc_frame`, `present_frame` with a damage rectangle), custom input devices, up to 16 displays, EDID and DPI settings | `build/libkrun/include/libkrun.h`, `libkrun_display.h`, `libkrun_input.h` | Read the headers |
| Tug builds libkrun with `blk,net` only: no GPU, input or sound device in `tugd` today | `vendor/libkrun/build.sh` | Read |
| libkrun panics on virtio-gpu cursor commands at the pin and at upstream main (7244f04, 2026-12-04). Main also panics on `SetScanoutBlob`. | `src/devices/src/virtio/gpu/worker.rs` at both commits | `grep` on both trees |
| libkrun's only sound back end at the pin is PipeWire. Upstream main removed `src/devices/src/virtio/snd`. | `audio_backends.rs` at the pin, `git diff --stat` pin to main | Read, diff |
| Upstream main is 631 commits ahead of the pin, the public header changed by 2207 lines to a builder style API, virglrenderer became an optional feature (`gpu-virglrenderer`), cross-domain socket paths are configurable, a DMABUF display API exists | `git log`, `git diff --stat`, `git show origin/main:...` | Fetched upstream into the build clone and read |
| The pinned libkrun serves virtio-fs DAX mappings on macOS and has an API for the window size | `passthrough.rs` `setupmapping`, `krun_add_virtiofs2` in `src/libkrun/src/lib.rs` | Read |
| Tug's kernel has `FUSE_DAX`, `VIRTIO_INPUT`, `INPUT_EVDEV`, `UINPUT`, `UHID`, `AUTOFS_FS`, `FHANDLE`, `TMPFS_XATTR`, `USER_NS`, `SQUASHFS` on, and `DRM`, `FB`, `SOUND`, `UDMABUF` off | `guest/kernel/config-arm64`, `tug.fragment` | `grep` |
| On macOS 27.0.1 the framework's Linux graphics device has one property (`scanouts`), at most one scanout, and no 3D or acceleration setting | SDK headers `VZVirtioGraphicsDeviceConfiguration.h`, runtime method list, `validate()` error for two scanouts | Read headers, ran `vzprobe` |
| A Linux desktop configuration (EFI, 2880x1800 scanout, USB keyboard, pointer, sound, SPICE clipboard, balloon, vsock, NAT, virtiofs) validates, and `validateSaveRestoreSupport()` passes for it | `tug-linux-gui-probe/vzprobe/output.txt` | Ran `vzprobe` (no VM was started) |
| Rosetta for Linux is installed on this Mac | `VZLinuxRosettaDirectoryShare.availability` = 2 | Ran `vzprobe` |
| macOS 27 adds custom virtio devices to the framework (queues, guest memory mapping, one shared memory region), USB passthrough, EFI secure boot. macOS 26 added vmnet networks that can be shared across processes. None of it is graphics for Linux. | SDK headers (`VZCustomVirtioDevice*.h`, `vmnet.h`), WWDC26 session 224 page | Read headers, `vzprobe` class check, fetched the session page |
| Hypervisor.framework maps an `IOSurface`'s memory into a guest: `hv_vm_map` returned 0 for a 2880x1800 BGRA surface, base and size 16 KiB aligned | `vzprobe/output.txt` | Ran `vzprobe` with the hypervisor entitlement |
| Tug's vsock path carries 6.8 to 9.2 Gbit/s Mac to container | `bench/phase3.md` lines 46, 104, 175 | Read |
| libkrun keeps closed vsock descriptors 5 s and spins a core when the guest closes first | `bench/phase3.md`, `PLAN.md` | Read |
| The Homebrew libkrun 1.19.8 on this Mac links MoltenVK and libepoxy and exports the GPU, display and input functions. `krunkit` 1.3.2 is installed. | `otool -L`, `nm -gU` | Ran both |
| steamac (Apache-2.0, 3564 stars, pushed 2026-12-05) pins libkrun `c4d283c2` and carries 25 patches on it, among them `SET_SCANOUT_BLOB` and cursor queue, runtime display resize, a CoreAudio sound back end, Venus blob mapping and fences on macOS, pause and resume. It also patches guest Mesa, the guest kernel and KosmicKrisp. | GitHub API, repository tree, `host/libkrun/build.sh` | Fetched. Patch names read, patch contents not read. Researcher's lead, confirmed. |
| ezvm (MIT) and RiftVM (MIT, macOS 27 only) exist and describe a virtio-gpu device built on the framework's custom virtio device API | GitHub API | Existence, licence and dates fetched. Their design claims are from the researcher's reading, not checked here. |
| Wawona is MIT and was pushed on 2026-12-06 | GitHub API | Fetched |
| wprs is Apache-2.0, a Smithay compositor that serializes instead of rendering, has an Xwayland bridge binary, session resumption, no dmabuf, unreliable drag and drop, last push 2026-08-31, 621 stars, not archived | Repository `LICENSE`, README, GitHub API | Fetched all three |
| Cocoa-Way 2.1.3 is GPL-3.0, Smithay plus Metal, has a rootless mode with one Mac window per toplevel, uses waypipe, has no Xwayland, and says its latency is still under investigation | Project README | Fetched |
| xwayland-satellite is MPL-2.0. waypipe is MIT. | Repository licence files | Fetched |
| WSLg: Weston with a RAIL shell and Xwayland and PulseAudio in a system distro, sockets projected into the user distro, shared memory through virtio-fs, Start Menu links from `.desktop` files, GPU frames copied through system memory | microsoft/wslg README | Fetched |
| OrbStack does not support graphical Linux apps (it points to XQuartz or xrdp). Its machines get Mac files at `/mnt/mac`, a built in SSH server, and Rosetta for amd64 machines. | docs.orbstack.dev/machines | Fetched |
| KosmicKrisp passed Vulkan 1.4 conformance in September 2026, needs macOS 26, and Khronos recommends it over MoltenVK on Apple silicon | Mesa docs, LunarG and Khronos posts, via search results | Search summaries, not read in full |
| UTM 5 beta runs Vulkan in Linux guests through Venus (QEMU), and reports that desktop rendering through Vulkan does not work on it, pointing users to virgl | UTM release notes and issues, via search results | Search summaries, not read in full |
| Asahi Linux's 2022 alpha ran a composited desktop with software rendering on M1 and called it "surprisingly usable" and "doesn't feel sluggish at all" | asahilinux.org/2022/03/asahi-linux-alpha-release | Fetched. It gives no frame rates. |
| The GUI prototype is a SwiftUI app with a sidebar and an `Engine` protocol for containers, images, volumes and networks | `tug-gui/app/Sources/Tug` | Read |

## 9. Unverified assumptions

| Assumption | Why it matters | Proved in |
|---|---|---|
| A stock GNOME desktop on llvmpipe at 2880x1800 with 6 vCPUs gives 45 to 60 fps for normal use and 15 to 30 fps for full screen animations | Decides the default resolution and whether the VM feels acceptable | Phase 0 item 1 |
| Suspend to disk and resume works in practice for a Linux guest with display, sound, clipboard and virtiofs (only the validation call was run) | Close-to-suspend is the answer to the memory problem | Phase 0 item 4 |
| wprs's server half builds static for aarch64 musl and runs in Tug's root filesystem | Saves about 20 h in phase 3 | Phase 0 item 2 |
| systemd runs cleanly in a runc container on Tug's kernel with the VM's network namespace and without `CAP_NET_ADMIN` | Machine design | Phase 0 item 5 |
| Damage plus LZ4 over vsock holds 60 fps for normal UI, and key to frame delay is 25 to 40 ms | Phase 3 quality | Phase 3 gate items 2 and 3 |
| Ubuntu and Fedora desktop images ship `spice-vdagent` and it shares the clipboard under their Wayland sessions | Clipboard in desktop VMs without guest tools | Phase 1 gate item 4. Fallback: the guest tools carry the clipboard. |
| A clone of a signed binary inside a generated bundle, signed ad hoc, launches without a Gatekeeper prompt and shows its own name and icon in the Dock | Launchers | Phase 4 gate item 1 |
| A launchd agent can open app bundles in the user's session and can play audio through `AVAudioEngine` | Session hosts and sound | Phases 3 and 4 |
| macOS does not write DAX-mapped frame files to disk fast enough to matter | Route A in phase 5 | Phase 5 spike |
| Venus on MoltenVK or KosmicKrisp runs Zink well enough for GTK and Chromium, and an unused GPU device costs the idle VM almost nothing | All of phase 6 | Phase 6 spike |
| RAIL in FreeRDP's SDL client on macOS is weak (search results suggest the option exists, nothing confirms how well it works) | Only affects a rejected option | Not planned |
| steamac's libkrun patches can be taken a few at a time, without its virglrenderer fork and its guest Mesa | Size of phase 6 | Phase 6, first step |
| Caker's seamless windows work as its pull request says (wlroots in the guest, vsock, `NSWindow` per toplevel), and wayvian passes Venus buffers as Metal textures into an `IOSurface` | Supports the chosen design and the phase 6 handoff | Researcher's reading, not checked here |
| Khronos deprecated MoltenVK on 2026-11-25 | Which host Vulkan driver phase 6 targets | Researcher's claim, not checked here. Phase 6 tests KosmicKrisp either way. |
| Parallels no longer offers Linux app windows on the Mac desktop (a 2026 forum thread asks for them back) | Background only | Not planned |
| The compositor costs about 20 MB per session | Memory with many apps open | Phase 3 gate item 13 |
| Effort numbers | Planning | Revisit after phase 0 |

## 10. Probe record

- `/Users/kratos/hehe/tug-linux-gui-probe/vzprobe/main.swift`, `probe.entitlements`, `output.txt`: the framework and `IOSurface` mapping probe. It starts no VM.
- The libkrun build clone under `build/libkrun` was fetched from upstream so main could be read with `git show`. Its working tree and checked out commit were not changed.
- Where the researcher's file and this plan differ: it says shared memory through virtio-fs (WSLg's fast path) is out of reach for a Mac client. The pinned libkrun does serve virtio-fs DAX mappings on macOS and Tug's kernel has `FUSE_DAX`, so phase 5 route A tries exactly that. It is unproven, not ruled out. The file also does not mention wprs, which is the base chosen for the compositor.
- Not run: the throwaway desktop VM boot (the load average was 11 to 23 during this work, above the limit of 8), and anything needing an install (Cocoa-Way, waypipe, wprs build). They are phase 0.
