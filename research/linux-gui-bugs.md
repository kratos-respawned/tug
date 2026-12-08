# Linux app windows: bugs and requests from a first-run session

Written 2026-12-08 on a fresh Mac (Apple silicon, macOS 26.3) that had never run Tug. Branch `integration/stable` at `8473b96`. The session built Tug from scratch, created a Debian machine and opened Firefox, GIMP, GNOME Text Editor and xterm as Mac windows.

Each item says what the user saw, what is known for certain, what is only a guess, and where to start. "Checked" means someone ran it. "Guess" means nobody did.

## Status at a glance

| # | Item | Status |
|---|---|---|
| 1 | VM stalls (RCU) and tugd at 100 to 200% CPU with a Postgres container | Not reproduced on a second Mac, see below |
| 2 | xterm and other X11 apps draw at half size | Fixed; third pass: every X11 program at 1x, scaled up by the Mac |
| 3 | GIMP can't be closed with ⌘Q or the close button | Fixed (likely cause), and a second ⌘Q ends an app that ignores the first |
| 4 | GIMP splash window is cut off | Not reproduced on a second Mac |
| 5 | Dragging or resizing a GIMP dialog leaves trails of old frames | Fixed |
| 6 | Mac user names with a dot break `tug machine create` | Fixed, merged |
| 7 | Linux cursors show as a yellow outline with a see-through middle | Fixed, merged |
| 8 | Fresh-Mac build and setup pitfalls | Done: README build section, early checks in the build scripts |

Second pass, 2026-12-08, on the owner's Mac (macOS 27, branch `fix/linux-app-window-bugs`), GIMP 2.10.36 in an Ubuntu 24.04 machine, xterm and `gtk3-demo` on X11 as controls. Results are under each item as **Second pass**.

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

**Second pass.** Not reproduced. Postgres 16 with `pgdata`, `data`, `init` and `scripts` bind-mounted from the Mac on a hand-started VM (4 CPUs, 8 GiB): first start with an init script, `pgbench -i -s 50` (5 M rows), `pgbench -c 8 -T 45` (12,800 tps, tugd at about 320%, which is the four vCPUs busy, not a stall), then `kill -9` of tugd mid-load and a boot with the container restarting on its own. Postgres stayed up for the rest of the session, two hours of GIMP, xterm and GTK windows beside it, and the console log has no RCU, hung task or blocked lines. With no stall there was nothing to sample. If it comes back: copy `console.log`, run `sample tugd 10`, and note what else ran (the earlier Mac's pgdata was an existing database, not a fresh one).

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

**Second pass, cause.** A race, not a reset. The compositor starts Xwayland when the first X11 program connects, so that program is already waiting on the socket when Xwayland comes up. Xwayland serves the socket once the window manager claims `WM_S0` (`listen_on_fds` in `hw/xwayland/xwayland.c`), and the bridge claimed it (`X11Wm::start_wm`) before writing the root properties, so the first program read no `Xft.dpi`. A second xterm in the same session drew at full size, and `xprop -root` showed the resources there all along.

**Fix.** `bridge/xwayland_xdg_shell/compositor.rs` passes Xwayland an `-initfd` socket, writes the root properties through it before `start_wm`, and holds that connection until the window manager is in (with `-terminate`, Xwayland would quit when its only client left). The first xterm of a session is now 522x314 points instead of 242x158; GIMP's menus and dialogs are at the Mac's scale too.

**Left.** A GTK3 program forced onto X11 (`GDK_BACKEND=x11`) now draws its text at double size, as it already did whenever it was not the first X11 program: it takes both `GDK_SCALE=2` and `Xft.dpi: 192`. GTK3 programs use Wayland in Tug, so this only shows when one is forced onto X11. Tk draws at 1x (it reads the screen's 96 DPI, not `Xft.dpi`).

**Third pass, one scale for every X11 program** (branch `fix/x11-uniform-scale`, Ubuntu 24.04 machine, 2x Mac). With `Xft.dpi: 192` and `GDK_SCALE=2` each toolkit scaled differently: GTK 2 and Tk scaled only their text, so GIMP's icons, brushes and spin boxes were half size and its first window 512x384 points, and GTK 3 on X11 doubled twice. Now X11 programs draw at 1x, as on a desktop that does not opt into client scaling, and the Mac scales the picture up with linear filtering:

- The bridge reads `TUG_X11_SCALE` (1, or 2 for `native`) from the agent (`bridge/constants.rs`). At 1 its buffers have scale 1, its X11 screen is the Mac's in points (tiled 3x3 as before, for the pointer outside a window), and the root resources say `Xft.dpi: 96`, `Xcursor.size: 24`. The session sets `XCURSOR_SIZE=24` and no `GDK_SCALE` (`guest/agent/gui/env.go`).
- `tug app run --machine <name> --x11-scale native` gives the old 2x for that session; a launcher carries it as `TugX11Scale` in its `Info.plist`.
- Found on the way: GTK 3 needs `XDG_RUNTIME_DIR` to use Wayland, and machines had none, so every GTK 3 program in a machine ran on X11 (`xlsclients` listed `gtk3-demo` without `GDK_BACKEND=x11`). The agent now makes `/run/user/<uid>` for app sessions and machine shells.
- Found on the way: a dialog GIMP hid (File > Open, Cancel) stayed on the Mac with its last frame until the pointer entered another window, because the bridge's last pointer window held a clone of its toplevel. Fixed in `remove_surface`.

Checked, mac scale: GIMP's first window 1024x738 points, the same as its X11 window in pixels (770 with the title bar), icons, brushes and text at a 1x desktop's size; File > Open a window of its own, 948x586 points, and clicks on the Places entry, Show All Files and Cancel each did that; the File menu opens under File; xterm 484x316, Tk 192x92 and `gtk3-demo` on X11 810x656 points, the last the same size as on Wayland (800x647, rows 23 points apart in both). Painting strokes with the brush: 53 to 57 frames a second over each second, 54 over 4.1 s including the pauses between strokes. foot and `gtk3-demo` on Wayland: a 600x400 pixel crop is the same to the pixel in a mac and a native session. Native: GIMP 512x384 points, xterm 522x314, Tk 184x61, `gtk3-demo` on X11 with doubled text, as before.

Looks: X11 text at 1x scaled up is soft at the edges next to Wayland's 2x, as on other desktops, never blocky. Menus are still drawn inside their parent's window (subsurfaces), as before.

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

**Second pass.** On this Mac the close button and ⌘Q closed GIMP, and with an unsaved image GIMP's "Quit GIMP" dialog came up as its own window. The cause that fits the report is item 5's: a dialog transient for another window (`WM_TRANSIENT_FOR`) was made a subsurface drawn inside its parent's Mac window, so an "unsaved changes" or file dialog could sit clipped or off the window's edge, and GIMP waited on it. Item 5's fix shows every such dialog as a window of its own. One more case: with a modal file dialog open, the first ⌘Q closes only the dialog; GIMP ignores the close of its main window until the dialog is gone. A second ⌘Q then closes it.

**Request done.** A second ⌘Q within 10 s of the first ends the app's session, as Force Quit would (`Sources/tugapp/main.swift`). Checked with a Tk window that ignores `WM_DELETE_WINDOW`: the first ⌘Q did nothing, the second ended the session. Later than 10 s, ⌘Q asks the app again, so answering an app's own "Cancel" does not arm a force quit.

## 4. GIMP splash window is cut off

**What the user saw.** The GIMP splash image shows with its right and bottom parts cut off. Not investigated.

**Guess.** The splash is a fixed-size undecorated window. Either the Mac window is sized from the logical size while the buffer is 2x (or the other way round), or the window geometry (`xdg_surface.set_window_geometry`) offset is ignored, so the image is shifted and clipped. Wrong scale on one axis would also cut both edges.

**Where to start.** Log the buffer size, buffer scale and window geometry the compositor sends for the splash, and the frame size `WindowHost.swift` gives the `NSWindow`. `docs/window-protocol.md` describes the messages.

**Second pass.** Not reproduced. The splash ("GIMP Startup", 961x551 points with its title bar) showed whole, with the window host attached before and after it mapped, on a 1512x982 main screen and Stage's 1280x800 display. If it comes back, note the screen's size: the splash is a titled window, and macOS shrinks a titled window that does not fit the screen's usable area, which would cut the right and bottom.

## 5. Trails when dragging or resizing a GIMP dialog

**What the user saw.** Moving or resizing GIMP's file dialog left copies of old frames behind, like a smear. Not investigated.

**Guess.** When the buffer size changes, the Mac side keeps the old pixels outside the new damage region and draws only the damaged part. The view or its layer is not cleared when the size changes, or damage is clipped to the old size. Moving a dialog inside the app (GTK draws its own shadow) may also send partial damage that the Mac copies over stale content.

**Where to start.**
- `guest/compositor/src/damage.rs` for what damage gets sent.
- `Sources/tugapp/SurfaceView.swift` for how a frame is drawn, and whether a resize redraws the whole surface.
- A quick test: force full damage on every size change and see if the trails stop.

**Second pass, cause.** `bridge/xwayland_xdg_shell/mod.rs` (`update_x11_surface`) made every X11 window with a parent (`WM_TRANSIENT_FOR`) a subsurface of the parent's toplevel, an upstream wprs choice. In Tug that draws a GIMP dialog inside the main window's picture, clipped to it, with a frame the bridge draws itself; moving it inside the parent repainted the parent around it and left old frames behind. GIMP's "Open Image" showed half off the main window's left and top edge.

**Fix.** A transient window that is not override-redirect is now an `xdg_toplevel` with `set_parent`, so the Mac shows it as a dialog window of its own. Menus and tooltips (override-redirect) stay as they were. Moving the dialog is now a Mac window move: 0 frames and 4% host CPU, no trails; growing it live runs at 48 to 49 frames a second.

**Jerky GIMP, measured after the fix** (2,000x1,400 pixel window, 1920x1080 image; frames presented per second, CPU as % of one core):

| Act | Path | fps | Host | Compositor | Bridge | Xwayland | GIMP |
|---|---|---|---|---|---|---|---|
| paint a stroke, 3 s | shared | 58 | 11 | 5 | 6 | 11 | 11 |
| paint a stroke, 3 s | vsock | 58 | 11 | 4 | 6 | 10 | 9 |
| fast stroke, 1 s | shared / vsock | 53 / 54 | 14 / 15 | 6 / 5 | 5 / 5 | 10 / 10 | 14 / 14 |
| grow the file dialog, 2 s | shared / vsock | 49 / 48 | 44 / 45 | 11 / 10 | 6 / 7 | 28 / 29 | 5 / 5 |
| xterm, grow, 2 s | shared / vsock | 47 / 47 | 37 / 35 | 8 / 8 | 5 / 4 | 13 / 13 | |
| gtk3-demo on X11, grow, 2 s | shared / vsock | 43 / 44 | 29 / 30 | 9 / 9 | 5 / 6 | 27 / 27 | |

Painting keeps up with the display on both paths, so what felt weird and jerky was most likely the dialogs drawn inside the main window, and the small first window: GIMP opens at the 1024x768 pixels its `sessionrc` keeps, which is 512x384 points at 2x.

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

**Second pass.** The README's install section now says to run `guest/build.sh` before `./build.sh`, that `BUILD_CONTEXT` must name a running engine, how to update an installed copy, and that the Tug app is built apart with `app/run.sh build` and lists nothing until a machine or VM exists. `./build.sh` stops at once without `build/guest/Image`, and `guest/build.sh` stops at once when its Docker engine does not answer. A single update command and an empty-state message in the app are not done.

## Requests that came up

Second pass: GPU acceleration not done, a project of its own (`research/linux-gpu.md`). Force quit done (item 3). The x86 ISO note done: the new VM sheet says an ISO named for amd64, x86_64, i386 or SteamOS cannot boot, and that machines run x86 programs through FEX (`app/Sources/Tug/Views/VMs/NewVMSheet.swift`, compiled, not driven).

- GPU acceleration for Linux apps. Today everything is software rendering (Mesa softpipe). `research/linux-gpu.md` has the plan.
- A way to force quit a Linux app from the Mac (see item 3).
- x86 images such as SteamOS can't boot in a VM (arm64 only). Machines can run x86 programs through FEX. Say this in the GUI when someone picks an x86 ISO.
