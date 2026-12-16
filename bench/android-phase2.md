# Android phase 2, first part: several apps at once, each in its own Mac window

Branch `feat/android-runtime`, 2026-12-16, from `c3d7925`. Dev tugd with `TUG_HOME=~/.tug-android-rt` (4 CPUs,
5,120 MiB, `TUG_NO_WINDOW_HOSTS=1`), the installed Tug running beside it, M4 Pro on mains power. The window host is
`build/rt-host/Tug Linux App RT.app` (the current host binary with `LSEnvironment TUG_HOME`), opened through Stage on
its hidden desk. Raw files and screenshots in `bench/results/android-phase2/`. Every result is from a run unless
marked.

## The problem

Each Android app is a task. Without the `pc` feature a task is fullscreen on the 1080x2400 display, and a fullscreen
task makes Android stop the tasks below it. Their layers leave SurfaceFlinger, Waydroid's composer drops their
Wayland windows (`cleanup_stale_windows`), and so opening a second app closed the first app's Mac window.

## Two routes, spiked

### Route 1: freeform tasks the size of the display (chosen)

`am start --windowingMode 5` on the running instance (`spike1-*.png`):
- Settings, then Files, both as freeform tasks: both `visible=true` in `dumpsys activity`, and two Mac windows,
  "Settings" and "Files", each 540x1200 points. Android's window manager hides a task only behind a fullscreen
  one, and Waydroid's own SurfaceFlinger patch (`0012-sf-Always-commit-layer-even-if-not-visible-in-multi-`) keeps
  sending covered layers to the composer in multi-window mode.
- Each task had Android's default freeform size, 577x1080 px, cascaded, and the framework's caption bar (back,
  minimise, maximise, close: Waydroid's patched legacy caption). The composer sizes every window to the display
  (`xdg_surface_set_window_geometry(0, 0, width, height)`), so the task floated in a white 540x1200 window
  (`spike1-freeform-default-settings.png`).
- `cmd activity task resize <id> 0 0 1080 2400` on both: both still freeform and visible, each now filling its
  window (`spike1-fullbounds-settings.png`, `spike1-fullbounds-files.png`). The caption was still there. The resize
  gave Files a new Mac window id: the composer dropped and remade the toplevel when its layers changed.
- `persist.wm.debug.caption_on_shell=true`, then a restart of Android's framework: no caption bar
  (`spike1-caption-on-shell-settings.png`). Android 13 leaves the freeform caption to WM Shell when this is set,
  and this image has no SystemUI, so nobody draws one. The prop is read when a process starts, so it belongs in
  the props file.
- A plain `am start` of a third app (the permission controller) gave a fullscreen task, and every freeform task
  under it went `visible=false`. So every new task has to be freeform, not only the ones Tug opens.
- `/data/system/display_settings.xml` with `<display name="local:0" windowingMode="5" />`, then a reboot of the
  instance: plain `am start` gave freeform tasks, at the default 577x1080.
- `am start --windowingMode 6` (multi-window, which fills its parent) came out freeform anyway for these tasks.
- `am start` has no option for launch bounds (`am help`), and Android 13 has no setting for the size of a new
  freeform task; `ActivityOptions.setLaunchBounds` is the public way.

### Route 2: one display per task (dropped)

`settings put global overlay_display_devices 1080x2400/420` made display 2; `am start --display 2` of Files ran it
there (`visible=true` on display 2, `spike2-overlay-display.txt`). No Mac window came: Files' layers are on display
2's layer stack, and the composer reads only the primary display (`hwc_prepare` and `hwc_set` take
`displays[HWC_DISPLAY_PRIMARY]`, `HWC_DISPLAY_TYPES_SUPPORTED` answers primary only, read in
`android_hardware_waydroid` lineage-20). The overlay display's own window on display 0 is named
`Overlay #1: ...`, not `TID:...`, and multi-window mode makes no window for such layers. A virtual display made by
an app has the same problem. This route needs either the composer changed to make a toplevel per display, or a
second Wayland client inside Android that reads each display's frames and injects input per display. Both are far
larger than route 1, so route 2 stopped there.

## What was built (route 1)
Every new task is freeform and fills the display, with no caption, from a plain `am start`:
- `persist.wm.debug.caption_on_shell=true` in `guest/android/props`.
- `guest/android/overlay/vendor/etc/display_settings.xml`: display 0 is freeform, so no app opens fullscreen over
  the others.
- A DexPatcher wrap of `TaskLaunchParamsModifier.getTaskBounds` in the patched `services.jar`
  (`guest/android/gms/spoof/patch/com/android/server/wm/`): a new freeform task with no launch bounds gets the whole
  display, in portrait. A first try, a `dev.tug.home/.Open` activity that started apps with
  `ActivityOptions.setLaunchBounds`, worked for Settings and Settings search but not for an app that starts its own
  next task: Files' `LauncherActivity` starts `FilesActivity` in a second task, which got the default 577x1080 at
  `[364,810][941,1890]`. The patch covers every task, so the activity was removed.
- The compositor (`guest/compositor/src/input.rs`): a click in a window that does not have keyboard focus gives it
  focus first, which makes Waydroid's composer call `setFocusedTask`, and holds that click and the pointer events
  after it for 100 ms before passing them on. Android took 41 ms from `setFocusedTask` to moving input focus
  (`click-race-oldbuild.txt`).

Building the root disk needed `--sysctl net.ipv6.conf.all.disable_ipv6=1` on the build containers: Alpine's mirrors
now resolve to IPv6 first and the dev VM has no IPv6 route, so `apk add` hung. The hotspot also dropped package
downloads, so several builds took two or three tries. The build scripts are unchanged.

## Results

Fresh instance on the new disk: `sys.boot_completed` 10.17 s, first window (Settings) 10.53 s (`boot-after.txt`),
against 10.30 and 10.64 s on the old disk earlier the same day.

Three apps at once (works). Settings, Settings search and the LineageOS logo (`PlatLogoActivity`) opened one after
another with `am start`. Each is a freeform task at `[0,0][1080,2400]` (`three-tasks.txt`), each has its own Mac
window of 540x1200 points, all three open at once, with no caption and nothing around the app:
`three-1-settings.png`, `three-2-search.png`, `three-3-lineage.png`. Files was the planned third app, but it hangs
on open in this image: its main thread waits in `MediaProvider.onCreate`, on `MediaCodec.createDecoderByType` asking
the media service for its codec list (`files-main-thread.txt`), so its activity never draws. That is not phase 2's
doing; it also hung in the route 1 spike.

Clicks and typing (do not work yet). Android sends a click to the top app at that spot, and every app covers the
whole display, so the window you click only gets the click if its app is on top in SurfaceFlinger. Two things stop
that:
- `setFocusedTask` moves the task to the front in the window manager (`wm_task_to_front`) but SurfaceFlinger's layer
  order does not follow. After a click on the logo window: window manager order Task 6, 5, 4; SurfaceFlinger z
  task 5 = 3, task 6 = 2, task 4 = 1; input order the same as SurfaceFlinger's. `am start -f 0x20000`
  (reorder to front) does update SurfaceFlinger. So the held click still lands on the old top app, and Android then
  raises that app because it was touched (`click-race-oldbuild.txt`; the same on the new compositor).
- The compositor's keyboard focus goes stale when Android raises an app on its own (a touch, an `am start`). A click
  on the window the compositor thinks is focused then sends no focus change at all, so nothing raises its app.

Keys go to Android's focused window, which is the top app, so typing "wifi" in the search window reached the logo app
(`type-2-search-oldbuild.png`). `click-1-settings.png` shows a click on Network & internet that did not open it.

Open time and memory, on the new disk, one run each (`after/`). Settings' cold start, `am start` to its Mac window:
0.38 to 0.39 s in 5 runs. Phase 1d measured 0.32 s on the old disk with a fullscreen task, on another day; I did not
rerun the old disk, so the 0.06 s gap is not yet tied to freeform. The target of 0.3 s is missed. Mac cost, 60 s
after each app opened:

| Open apps | VM on the Mac | Window host | Mac windows |
|---|---|---|---|
| none | 1,253 MB | 22 MB | 0 |
| Settings | 1,378 MB (+125) | 42 MB (+20) | 1 |
| + logo | 1,507 MB (+129) | 150 MB (+108) | 2 |
| + search | 1,615 MB (+108) | 182 MB (+32) | 3 |

Each extra app cost the Mac 140 to 237 MB in total. The window host's 108 MB step with the logo app is not explained
yet; the logo is a full-screen animation and the host may keep more buffers for it.

## Not done or not checked

- Clicks and typing per window, above. Next step: a second wrap in the patched `services.jar`, on
  `ActivityTaskManagerService.setFocusedTask(int, ActivityRecord)`, that applies the new layer order after the move
  (`assignWindowLayers` on the task's display and a traversal), then check SurfaceFlinger's z against the window
  manager's order; and in the compositor, send keyboard leave and enter again on a click in the focused window, so
  Android raises its app even after it moved focus on its own.
- Closing one Mac window while the others stay. Not tried. Stage's `close` quits the whole host, so it needs
  `cmd+w` or a close of one window.
- Spare hand-out and thaw times on the new disk, and a run of the old disk (`build/guest/rootfs-before.img`) on the
  same day for the before numbers.
- Freeze and thaw with three windows open.
- The GPU VM run (`build/tug-gpu` with `TUG_GPU=venus` is prepared, with the new root disk).
- Non-resizeable apps: Android may still open them fullscreen, which hides every other app. Not tried.
- Hover and scroll over a background window go to Android's top app, like clicks.
- Known host bug: the window host crashed when its session ended (`EXC_BREAKPOINT` in `SurfaceBuffers.deinit`,
  "Semaphore object deallocated while in use") after an instance restart.
