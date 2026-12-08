# Linux app windows: bugs and requests from a first-run session

Written 2026-12-08 on a fresh Mac (Apple silicon, macOS 26.3) that had never run Tug. Branch `integration/stable` at `8473b96`. The session built Tug from scratch, created a Debian machine and opened Firefox, GIMP, GNOME Text Editor and xterm as Mac windows.

Each item says what the user saw, what is known for certain, what is only a guess, and where to start. "Checked" means someone ran it. "Guess" means nobody did.

## Status at a glance

| # | Item | Status |
|---|---|---|
| 1 | VM stalls (RCU) and tugd at 100 to 200% CPU with a Postgres container | Open, cause not found |
| 2 | xterm and other X11 apps draw at half size | Open, half investigated |
| 3 | GIMP can't be closed with ⌘Q or the close button | Open, not started |
| 4 | GIMP splash window is cut off | Open, not started |
| 5 | Dragging or resizing a GIMP dialog leaves trails of old frames | Open, not started |
| 6 | Mac user names with a dot break `tug machine create` | Fixed, uncommitted |
| 7 | Linux cursors show as a yellow outline with a see-through middle | Fixed, uncommitted |
| 8 | Fresh-Mac build and setup pitfalls | Docs request |

Uncommitted changes on `integration/stable` (items 6 and 7): `Sources/TugCore/Machines.swift`, `Sources/tug/Machines.swift`, `Sources/tug/Apps.swift`, `Sources/tugapp/Cursors.swift`, `app/Sources/Tug/Live/LiveEngine.swift`.

## Setup used to reproduce

```sh
tug machine create debian            # Linux user is the Mac user name up to the first dot
tug machine shell debian -- sudo apt-get install -y firefox-esr gimp gnome-text-editor xterm
tug app run --machine debian gimp
tug app run --machine debian xterm
```

Useful handles:
- Logs: `~/.tug/tugd.log`, and `~/.tug/console.log` for the VM console. The console log starts over on every boot, so copy it before restarting.
- Root shell in the VM: `docker --context tug run --rm --privileged --pid=host alpine nsenter -t 1 -m -n sh -c '...'`
- Session environment given to apps: `GDK_SCALE=2`, `GDK_BACKEND=wayland,x11`, `QT_QPA_PLATFORM=wayland;xcb`, `DISPLAY=:N`, `WAYLAND_DISPLAY=/run/tug/gui/wayland-N` (`guest/agent/gui/env.go`).
- To ship a guest change only: `guest/build.sh`, copy `build/guest/rootfs.img` over `~/tug/share/tug/rootfs.img`, restart the VM.
- To ship a tugapp change only: `./build.sh`, then swap `~/tug/Tug Linux App.app`.

## 1. VM stalls while a Postgres container runs

**What the user saw.** Linux windows froze and commands hung. `xprop` in the VM never returned.

**Checked.**
- `~/.tug/console.log` showed `rcu_sched detected stalls on CPUs/tasks` on two boots in a row (08:48 and 08:52 UTC).
- Both stalls came about a minute after the container `core_pg_db` started. It runs on the `tug` Docker context with its data folder bind-mounted from the Mac (`~/Desktop/work/backend-core/database/pgdata`, plus `data`, `init` and `scripts`).
- `tugd` used 100 to 200% CPU on the Mac during the stall.
- The Mac was not asleep. A screen-lock helper kept it awake.
- The kernel had not changed since the morning, when the VM ran fine.
- A later boot (09:01) with the same container showed no stall at the last check.
- A copy of the stall log, which will not survive a reboot of the Mac: `/private/tmp/claude-2001905465/s/821967783740/scratchpad/console-rcu-stall.log`

**Guess.** Postgres does a lot of small `fsync` and file writes on the bind mount during first start or recovery. If every write crosses into `tugd` (virtiofs or the file watcher, see the `watching ...pgdata` line in `tugd.log`), `tugd` may block the vCPU threads long enough for RCU to complain. The file watcher on a busy Postgres data folder is a suspect on its own.

**Where to start.**
- Reproduce: start a Postgres container with a bind-mounted data folder on the `tug` context and watch `console.log` and `tugd`'s CPU.
- Sample `tugd` during the stall (`sample tugd 10`) to see which thread burns CPU.
- Try the same container with a named Docker volume instead of a bind mount. If the stall goes away, the bind-mount path is the cause.
- See `research/bind-mounts.md` for how the mounts work.

**Request.** Whatever the cause, a database on a bind mount must not stall the whole VM and every Linux window with it.

## 2. X11 apps draw at half size

**What the user saw.** xterm works but its text and window are tiny, about half the size of Wayland apps like Firefox and GIMP.

**Why it matters.** Wayland apps get 2x scale from `GDK_SCALE=2` and the compositor. X11 apps run through Xwayland and only scale up if they read the X resources `Xft.dpi: 192` and `XTerm*faceName`. Without those, xterm uses a bitmap font at 96 DPI, which looks half size on a Retina screen.

**Checked.**
- `guest/compositor/src/bridge/xwayland_xdg_shell/wmname.rs` `set_up_root` writes the root window properties `_NET_SUPPORTING_WM_CHECK`, `_NET_WM_NAME = "LG3D"` and `RESOURCE_MANAGER = "Xft.dpi:\t192\nXcursor.size:\t48\nXTerm*faceName:\tMonospace\n"`. It opens its own X connection, writes them, and closes it.
- It is called from `compositor.rs` on `XWaylandEvent::Ready`, after `X11Wm::start_wm`.
- Temporary logging showed `set_up_root` returns OK, with the right socket path (`/run/tug/gui/machines/<name>/.X11-unix/X0`).
- After that, `xprop -root` from an X11 client shows `_NET_SUPPORTING_WM_CHECK` set to smithay's own window (0x200002), not to ours, and no `RESOURCE_MANAGER` at all. `_XKB_RULES_NAMES` is present.
- In the log, Xwayland's keymap compile output comes after our "set_up_root ok" line.
- Properties set by hand later with `xprop -root -set ...` survive.
- Adding `-noreset` to the Xwayland arguments (`["-shm", "-nolock", "-ac"]`) did not help. Note: the rootfs installed in `~/tug` on this Mac was built with `-noreset` and some temporary logging. Source has both reverted. Rebuild the rootfs before testing.

**Guess.** Something resets or overwrites the root window after we write to it. Candidates:
- smithay's `X11Wm::start_wm` writes `_NET_SUPPORTING_WM_CHECK` itself, maybe after ours because its requests are queued on a different connection and flushed later.
- Xwayland resets the server when the last client disconnects. Our connection may be the only one at that moment. `-noreset` should have stopped this, so this is less likely, but confirm the flag reached the process (`ps` in the VM).
- `RESOURCE_MANAGER` may be wiped when the keymap loads, since that happens after us.

**Where to start.**
- Run `xprop -root -spy` as the first X11 client and watch which property changes when. This was the next planned step. It hung only because of item 1.
- Simplest fix to try first: write the properties on the window manager's own connection after `start_wm` has flushed, or set them again when the first X11 client maps a window.
- Fallback that skips the root window: set `Xft.dpi` with `xrdb` from the agent before starting the app, or pass `-dpi 192` to Xwayland.
- Check with xterm, and with one more X11 app (`xeyes`, `xclock`) so the fix is not xterm-specific.

## 3. GIMP can't be closed

**What the user saw.** ⌘Q and the red close button do nothing to GIMP.

**Checked (code reading only).**
- ⌘Q: `Sources/tugapp/main.swift` `applicationShouldTerminate` sends `.close` for every top-level window, sets `quitting`, and cancels the quit. The app quits only when the last window goes (`lastToplevelRemoved`).
- Close button: `Sources/tugapp/WindowHost.swift` `windowShouldClose` sends `.close` for that window.
- The compositor turns `Incoming::Close(id)` into `toplevel.send_close()` (`guest/compositor/src/session.rs` around line 1008). For X11 windows the bridge calls `x11_surface.close()` (`bridge/xwayland_xdg_shell/decoration.rs`).

**Guess.** Any of these would explain it:
- GIMP answers close with a "quit without saving?" dialog, and that dialog never shows up on the Mac, or shows behind the main window.
- The close message goes to the wrong surface id, for example the splash or an image window instead of the main window.
- GIMP may have come up on X11 through the bridge, and `x11_surface.close()` sends `WM_DELETE_WINDOW` only if the window lists it in `WM_PROTOCOLS`; otherwise it does nothing.

**Where to start.**
- Check if GIMP is a Wayland or X11 client (`WAYLAND_DEBUG=1`, or look for it in `xlsclients`).
- Log the `.close` messages on both sides with their surface ids.
- Compare with GNOME Text Editor with unsaved text, which should show a save dialog the same way.

**Request.** If a Linux app ignores close, ⌘Q should still be able to end it after a timeout or a second ⌘Q, as macOS offers Force Quit.

## 4. GIMP splash window is cut off

**What the user saw.** The GIMP splash image shows with its right and bottom parts cut off. Not investigated.

**Guess.** The splash is a fixed-size undecorated window. Either the Mac window is sized from the logical size while the buffer is 2x (or the other way round), or the window geometry (`xdg_surface.set_window_geometry`) offset is ignored, so the image is shifted and clipped. Wrong scale on one axis would also cut both edges.

**Where to start.** Log the buffer size, buffer scale and window geometry the compositor sends for the splash, and the frame size `WindowHost.swift` gives the `NSWindow`. `docs/window-protocol.md` describes the messages.

## 5. Trails when dragging or resizing a GIMP dialog

**What the user saw.** Moving or resizing GIMP's file dialog left copies of old frames behind, like a smear. Not investigated.

**Guess.** When the buffer size changes, the Mac side keeps the old pixels outside the new damage region and draws only the damaged part. The view or its layer is not cleared when the size changes, or damage is clipped to the old size. Moving a dialog inside the app (GTK draws its own shadow) may also send partial damage that the Mac copies over stale content.

**Where to start.**
- `guest/compositor/src/damage.rs` for what damage gets sent.
- `Sources/tugapp/SurfaceView.swift` for how a frame is drawn, and whether a resize redraws the whole surface.
- A quick test: force full damage on every size change and see if the trails stop.

## 6. Mac user names with a dot (fixed, uncommitted)

**What broke.** `tug machine create` failed with `"gaurav.bhandari" cannot be a Linux user name`. The machine images check the name against `^[a-z_][a-z0-9_-]{0,31}$` (`guest/agent/machines/create.go`), and Mac names like `first.last` have a dot.

**Fix.** The user chose to keep the Linux check and cut the name at the first dot. `Sources/TugCore/Machines.swift` adds `machineUserName`, and the three places that used `NSUserName().lowercased()` now use it: machine create (`Sources/tug/Machines.swift`), `tug app run --machine` (`Sources/tug/Apps.swift`), and the GUI's create button (`app/Sources/Tug/Live/LiveEngine.swift`).

**Open.** Two Mac users `john.smith` and `john.doe` on the same Mac would both map to `john`. Fine for now. Machines are per Mac user.

## 7. Cursor drawn as a yellow outline (fixed, uncommitted)

**What broke.** Linux cursors (from apps that send their own image) showed as a yellow outline with a see-through middle, which is hard to see.

**Why.** Wayland cursor pixels are ARGB8888 in little-endian order, so the bytes in memory are B, G, R, A. `NSBitmapImageRep` ignores the `.thirtyTwoBitLittleEndian` format flag and reads them as A, R, G, B, which swaps the colours and the alpha.

**Fix.** `Sources/tugapp/Cursors.swift` `use(_ image:)` now builds a `CGImage` with `byteOrder32Little | premultipliedFirst`. A standalone test confirmed opaque black, white, transparent and red pixels come out right.

## 8. Fresh-Mac build pitfalls (docs request)

These cost time on a Mac that had never built Tug. They belong in `README.md` or `AGENTS.md`.

- `./build.sh` fails with a missing `build/guest/Image` until `guest/build.sh` has run once. Say the order, or have `./build.sh` say what to run.
- `guest/build.sh` needs OrbStack running (it builds inside OrbStack containers). It fails late and not clearly when OrbStack is stopped. Check for it at the start.
- The GUI (`app/run.sh build`) is separate from `./build.sh`. The VM screen and the app launchers in the GUI are empty on a new Mac because there are no VMs or machines yet, not because the build is missing them. An empty state that says "no machines yet, create one" would save the confusion.
- Updating an installed copy: `tug stop`, stop `tugd`, `ditto build/tug ~/tug`, `tug install`. Worth a single command.
- The default Docker context on this Mac is `orbstack`, but some containers had been created on the `tug` context. Easy to lose track of which VM a database lives in (see item 1).

## Requests that came up

- GPU acceleration for Linux apps. Today everything is software rendering (Mesa softpipe). `research/linux-gpu.md` has the plan.
- A way to force quit a Linux app from the Mac (see item 3).
- x86 images such as SteamOS can't boot in a VM (arm64 only). Machines can run x86 programs through FEX. Say this in the GUI when someone picks an x86 ISO.
