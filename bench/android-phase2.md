# Android phase 2: several apps at once, each in its own Mac window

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
- Clicks follow the window (second part, below): two more wraps in the patched `services.jar` and a click rule in the
  compositor for Waydroid windows.

Building the root disk needed `--sysctl net.ipv6.conf.all.disable_ipv6=1` on the build containers: Alpine's mirrors
now resolve to IPv6 first and the dev VM has no IPv6 route, so `apk add` hung. The hotspot also dropped package
downloads, so several builds took two or three tries. Every build script that runs `apk add` in a container now passes
the flag (agent, vmtools, kernel, mesa, compositor, root disk); the compositor and root disk builds of the second part
ran with them as they are, on the dev tugd's context.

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

## Second part: clicks and typing reach the window you use

Same day, same dev tugd and host; the runs below are on the second part's build, the last ones on a root disk built
from this commit (`services.jar` and compositor identical by md5 to the ones swapped into the running VM before).

### Why clicks went to the wrong app

Every app covers the whole display, so Android sends a click to its top app in SurfaceFlinger's layer order, which is
the order Android's input dispatcher hit-tests in. Two causes, both confirmed:
- `setFocusedTask` (what Waydroid calls when a window gets keyboard focus, also `am task focus`) moved the task to the
  front in the window manager but never changed the layers. `spike/android/rt-order.sh` prints both orders: after
  `am task focus 4` the window manager had 4 6 5 and input still 6 5 4, also 2 s later; SurfaceFlinger's task layers
  kept z 3, 2, 1 for tasks 6, 5, 4. The cause is in Android 13 itself: `DisplayContent.layoutAndAssignWindowLayersIfNeeded`
  assigns layers only when focus did not move, and `updateFocusedWindowLocked` assigns them on a focus move only when
  the input method's target changes; a reorder normally gets its layers from an app transition, which `setFocusedTask`
  does not start. That is why `am start -f 0x20000` (a reorder with a transition) fixed the order and focus did not.
- The compositor's keyboard focus goes stale when Android raises an app by itself, so a click on the window it
  believed focused sent no focus change.

### What was built

- `guest/android/gms/spoof/patch/com/android/server/wm/DisplayContent.java`: a wrap that assigns the layers before
  `layoutAndAssignWindowLayersIfNeeded`, so every reorder gets them, a raise from a touch included. Cheaper existing
  paths were checked first: `moveTaskToFront` and the reorder start fix the layers only through an app transition,
  which waits for windows to draw; this wrap adds one walk of the window tree to a reorder.
- `.../ActivityTaskManagerService.java`: `setFocusedTask(int)` returns, when it moved the top task, only after Android's
  input has the new order (`WindowManagerService.syncInputTransactions`, the call tests use to sync injected input).
  Waydroid's composer calls `setFocusedTask` through its task HAL, a synchronous HIDL call, from its Wayland thread in
  the keyboard enter handler, and handles the click after it on the same thread, so the click waits exactly as long as
  Android needs.
- The compositor (`guest/compositor/src/input.rs`): a press in a Waydroid window (app id `waydroid.<package>`) first
  gives that window keyboard focus again, leave then enter, so Waydroid raises its app even when the compositor
  believed it focused. When the app is already on top, Android returns at once (`setFocusedTask-alreadyTop`). The
  100 ms hold of the first part is gone; other sessions' clicks are as before phase 2.
- The window host: Window > Close (cmd+w) asks the app to close that one window; `performClose` refused Android's
  windows because they have no close button. Two host bugs this hit are fixed: a frame of a window that just closed
  named a canvas the guest had removed, which ended the whole session connection, and the host then crashed in
  `SurfaceBuffers.deinit` (libdispatch traps on a semaphore freed below its starting value, the crash the first part
  saw at session end).

### Results

Three apps open (Settings, Settings search, the LineageOS logo), each its own Mac window, clicks through Stage.

- A click in each window, in turn, landed in that app, each while another app was on top: the Settings back arrow went
  back to the Settings list (`input-1-settings.png`, `.txt`), the search field of Settings search took the caret
  (`input-2-search.txt`), the logo changed colour (`input-3-lineage.png`, `.txt`). Each `.txt` has the logcat
  lines: `wm_task_to_front`, `wm_focused_root_task ... setFocusedTask`, input focus moving, then the press
  (`input_interaction`) in the clicked app, and both orders before and after.
- Typing: w, i, f, i pressed into the search window showed "wifi" and its results there (`input-2-search-typed.png`).
  Stage's `type` tool put "aaaa" in the field instead; `press` of each key typed the right letters. Not looked into.
- 10 clicks in a row, each into a different window than the one before (search, logo, Settings, ... about 150 ms
  apart): 10 of 10 landed in the window clicked (`input-10-clicks.txt`, checked by `spike/android/rt-clicks.py` from
  `input-10-clicks-logcat.txt`). From the raise to the press: 15 to 42 ms, against the fixed 100 ms hold before.
- Stale focus: the last click was in the search window, then Android raised Settings by itself
  (`am start -f 0x20000`); a click in the search window raised search and landed there (`input-stale-focus.txt`).
- A Linux app session still gets its click with no hold: `wev` in a container on the same compositor
  (`linux-click-wev.txt`) got motion then press 19 ms and 17 ms apart, Stage's own spacing of the two events.
- Closing one Mac window (Window > Close, cmd+w): on the logo window, Android removed the logo task (`remove-task`),
  the other two windows stayed, and a click in Settings then a click and "wifi" in search landed in each
  (`close-one-window.txt`, `close-1-settings-after.png`, `close-2-search-after.png`). Stage's `press cmd+w` did not
  reach the menu, as the host is kept from taking the front, so the run used Stage's `menu`.

Seen once, not explained: before the host fixes, after the host crashed and an app was opened with no host attached,
the compositor closed Waydroid's connection; Waydroid's composer aborted ("Wayland client was disconnected"),
Android's display stack restarted, and the new composer had no task service (no app names in titles, closing a
window did nothing). Not seen again on the fixed host; not retried.

## Not done or not checked

- (Run later the same day, see "Cost against phase 1d"; the three items below were not run when this part was written.)
- Settings' cold open, new disk against `build/guest/rootfs-before.img` the same day: not run. The 0.38 s against
  phase 1d's 0.32 s is still not tied to freeform.
- Spare hand-out and thaw times on the new disk: not run.
- Freeze and thaw with three windows open: not run.
- The GPU VM run (`build/tug-gpu` with `TUG_GPU=venus` is prepared, with the new root disk): not run.
- Keys follow the Mac key window's last click, not a raise Android makes by itself afterwards (an app that brings
  another app's existing task forward): typing then reaches the raised app until the next click.
- Scroll and hover over a background window still go to Android's top app; giving focus on scroll would take the
  keys from the key window.
- Non-resizeable apps: Android may still open them fullscreen, which hides every other app. Not tried.

## Third part: launchers and one Dock icon per app (2026-12-18)

Same dev tugd and settings, after a rebuild of every `build/` folder (the Docker engine was OrbStack, context
`orbstack`; the image's `services.jar` was copied out of the dev data disk through a read-only loop mount in an
OrbStack container, since the dev tugd could not run before its root disk existed). Raw files and screenshots in
`bench/results/android-phase2/apps/`. Every result is from a run unless marked.

What was built:
- A helper in Android, `guest/android/apps` (`dev.tug.apps.Apps`, 2.4 KB of dex in
  `/system/framework/tug-apps.jar`), run by the agent with `app_process` as scrcpy's server is: no APK. It prints every
  launcher activity with its label and its icon as a 256x256 PNG. It needs the boot classpath, which only init's
  services have, so the agent takes it from zygote's environment, and adaptive icons need an application context, which
  it makes itself.
- The agent runs the helper once the instance has booted and again whenever `/data/system/packages.xml` is rewritten
  (inotify through `/proc/<init>/root`, 1 s settle), and adds the apps to `gui apps`. `AppShims` writes
  `Tug Apps/<Name>.app` for them as it does for machine apps, with `TugAndroid` in the launcher's `Info.plist`.
- Several window hosts on one session. A host's `hello` may claim an app id; the compositor gives each toplevel to the
  host that claimed its app id, else to the host without a claim (`docs/window-protocol.md`, Changes). An Android
  launcher asks tugd for `android open <instance> <package/class>`, attaches with the claim `waydroid.<package>`, and
  the agent runs `am start` once the claim is in, so the first window never reaches tugd without a host. tugd opens a
  host with a claim, in the app's launcher when there is one, for any Waydroid app id with a window and no host (an app
  Android opened by itself).

Results:
- Rebuild check: a new instance (`fresh`, handed the frozen spare) ran Settings in a Mac window through Stage
  (`rebuild-fresh-settings.png`). A cold boot of a new instance was not run; the `android` instance cold-booted at
  every VM start and wrote its launchers each time.
- Two Android apps from their launchers: Settings and GMS test opened as two processes, each a foreground app with its
  own name and bundle id (`dev.tug.app.android.com.android.settings-...`, `dev.tug.app.android.dev.tug.gmstest-...`);
  the session listed both claims and one window per app (`two-apps-dock.txt`, `launcher-settings.png`,
  `launcher-gmstest.png`, icons `icon-Settings.png`, `icon-GMS-test.png`). The Dock itself was not looked at: Stage's
  desk is hidden, so the evidence is the process list (`lsappinfo`), not a picture of the Dock.
- Installing the test APK (`gmstest-debug.apk`, 12.8 MB): its launcher was there 2.04 s after `adb install` started
  (the install returned after 0.08 s); a second install, after the uninstall, 13.54 s, install time included
  (`install-launcher.txt`). `adb uninstall`: the launcher was gone 2.11 s after it started (`uninstall-launcher.txt`).
- Linux launchers: an Alpine machine with `foot` got `Foot.app`, which opened its window under its own app as before
  (`linux-launcher-foot.png`).
- Launcher to window, 5 runs, Settings, timed by the host from its own start to its first window shown: 0.374 s with
  Settings' process cold, then 0.218, 0.219, 0.189 and 0.240 s with its process cached (Quit closes the task, Android
  keeps the process). GMS test's first open: 0.454 s (`launcher-to-window.txt`, `memory-two-apps.txt`). Not counted:
  the time macOS takes from the click to the host's `main`.
- Helper per icon refresh, 3 apps, 5 runs: 898 to 929 ms, peak RSS 149 MB, which counts the shared framework pages the
  process maps; it exits after each refresh (`helper-runs.txt`). In the agent: 901 ms to 1.02 s.
- Window host per Android app: 37 MB footprint with one 540x1200 window (Settings alone 37 MB; with GMS test open,
  Settings 47 MB and GMS test 37 MB) (`memory-one-app.txt`, `memory-two-apps.txt`). Against the 140 to 237 MB per extra
  app of the second part, which also held Android's own cost of the app: that part could not be read in this run,
  since tugd's footprint fell from 2,196 to 1,454 MB while the second app opened (compaction returning memory), so the
  Android side of an extra app is not measured here.

Not done or not run:
- Transparent parts of Android windows still show white: not fixed and not looked into in this round.
- tugd opening a host for an app id with no host (an app Android starts by itself) is built but was not exercised: the
  runs had `TUG_NO_WINDOW_HOSTS=1`, and no app opened another package's window.
- Files' launcher was written but not opened (Files hangs on open in this image, as before).
- The pre-phase-2 disk is built (`build/guest/rootfs-before.img`, from `c3d7925`) but the A/B against it was not run.
- `swift test`: one failure in `PortForwardsTests` ("port is already allocated" on 0.0.0.0:58150), which this change
  does not touch; every other test passed. Agent tests passed in its build.

## Cost against phase 1d (2026-12-18)

Question: did phase 2 (freeform tasks, the layer and focus wraps in `services.jar`, the compositor's click rule) make
Android instances slower or heavier than phase 1d? Same dev tugd (`~/.tug-android-rt`, 4 CPUs, 5,120 MiB), the same
day, one disk then the other, restarted with `spike/android/rt-swap-disk.sh old|new`. The old disk is
`build/guest/rootfs-before.img` (built from `c3d7925`), the new one `build/guest/rootfs.img`. The swap script printed
the window mode each time: `mode=fullscreen` and no `display_settings.xml` on the old disk, `mode=freeform` and
`/vendor/etc/display_settings.xml` on the new one (`swap-*.txt`; `swap-new-3.txt` was cut by a closed pipe, see
`swap-new-3-note.txt`). The old disk booted and showed Settings before anything was timed
(`old-disk-settings.jpg`). Raw files are in `bench/results/android-phase2/cost/`. Scripts: `rt-phase2.sh open`,
`rt-phase1d.sh handout|thaw|cost`, `rt-order.sh` and `rt-clicks.py` as they were, plus two small new ones,
`rt-cost.sh` (waits once if the load is above 8, writes the battery, load and free memory before and after each
run into `<run>-env.txt`) and `rt-empty.sh` (the empty VM with a 100 s settle), and `rt-freeze3.sh` (item 4, built from
the same helpers).

**Conditions, which differ from phase 1d.** The Mac ran on battery the whole time (93 % falling to 31 %, `pmset` in
every `*-env.txt`, no mains available), and two other dev VMs ran beside it: load average 3.6 to 6.5 during runs
(8.5 at the very start, so the first open run waited 120 s once, `open-old-a/open-old-a-env.txt`), free memory 35 to 64 %.
Phase 1d's numbers were taken on mains with a different load, so an absolute gap to phase 1d is not evidence of
anything; the old disk against the new disk on the same day is the comparison. The battery, load and free memory are
recorded per run of five (before and after), not per single start; every timing file carries its own load line.

### 1. Settings' cold open, `am start` to its Mac window (window host attached through Stage)

| Run | Seconds, 5 runs in order | Median | Raw files |
|---|---|---|---|
| Old disk, first | 0.41, 0.40, 0.41, 0.40, 0.30 | 0.40 | `open-old-a/` |
| New disk | 0.40, 0.42, 0.41, 0.40, 0.41 | 0.41 | `open-new/` |
| Old disk, again | 0.29, 0.31, 0.42, 0.40, 0.41 | 0.40 | `open-old-b/` |

The old disk gave 0.40 s as the median of all ten (0.29 to 0.42) and the new disk 0.41 s (0.40 to 0.42). Three of the ten old
runs were fast, at 0.29 to 0.31 s, and none of the five new runs were. Five runs cannot show whether the new disk has no
fast runs or just missed them. If freeform costs time, it costs the 0.1 s between the fast and the common run in some
share of opens, not the common 0.40 s. The 0.38 s of the first part and the 0.32 s of phase 1d sit between the two
modes, so the gap was the day, not freeform.

### 2. Spare hand-out and thaw (5 each, `rt-phase1d.sh handout` and `thaw`)

| | New disk | Old disk | Phase 1d |
|---|---|---|---|
| Hand-out of the frozen spare to Settings' first window, s | 0.70, 0.67, 0.64, 0.52, 0.45; median 0.64 (`handout-new/`) | 0.59, 0.47, 0.52, 0.78, 0.62; median 0.59 (`handout-old/`) | median 0.47 (0.46 to 0.49) |
| Thaw to Settings' window, s | 0.55, 0.46, 0.46, 0.56, 0.47; median 0.47 (`thaw-new/`) | 0.51, 0.49, 0.50, 0.51, 0.49; median 0.50 (`thaw-old/`) | median 0.46 (0.37 to 0.49) |
| The thaw command itself, s | 0.02 to 0.03 | 0.02 to 0.04 | |

Thaw is the same on both disks and the same as phase 1d. Hand-outs were slower than phase 1d on both disks
(0.59 and 0.64 s against 0.47 s), so that gap is this day's Mac (battery, load 4 to 5.5), not freeform. The
0.05 s between the disks is smaller than the spread of five runs on either disk (0.30 s old, 0.25 s new); the new
disk's runs fell from 0.70 to 0.45 s over the five, the old one's did not, and that trend was not looked into. A cold
boot of the first instance to Settings' window: 10.33 s on the new disk, 10.38 s on the old one
(`handout-new/handout-first-boot.txt`, `handout-old/handout-first-boot.txt`).

### 3. Mac memory, idle (Tug's `hostMemoryBytes`, MB, after the 100 s settle and one compaction)

| Setup | Old disk | New disk | Raw files |
|---|---|---|---|
| Empty VM, no Android running | 586 | 644 | `empty-old/empty.txt`, `empty-new/empty.txt` |
| One idle instance, spare frozen | 1,192 and 1,245 | 1,278 and 1,275 | `idle-old/cost-frozen.txt`, `idle-old-2/`, `idle-new/`, `idle-new-2/` |
| One idle instance, no spare | 1,112 and 1,193 | 1,221 and 1,220 | `cost-one.txt` in the same four folders |
| Android's own share (one idle, no spare, less the empty VM) | 526 and 607 | 577 and 576 | |

Each disk was sampled twice, old, new, old, new, one VM restart apart. The Mac's free memory was 54 % at the first
old sample and 42 to 44 % at the other three, and the old disk moved by 81 MB between its own two runs. The two
samples taken at 42 to 44 % free put the new disk 27 MB over the old one (1,193 against 1,221 and 1,220 MB, no spare);
against the first old sample the gap is 109 MB. So the new disk is about 27 MB heavier at idle when the Mac's state is
matched, and the Mac's state alone moves the figure by 81 MB; this does not show freeform costing memory, and it
does not rule out 30 MB. The
`cost-empty.txt` files inside the `idle-*` folders are not used: their 30 s settle follows a boot (1,392 to 1,542 MB
in three of four), only `idle-old/cost-empty.txt` (651 MB) was taken from a VM that had been stopped for minutes.
Phase 1d's run 6 had 1,140 to 1,149 MB for one idle instance, with the spare killed; the old disk gave 1,112 and
1,193 MB today, so the old disk is about where phase 1d was. The empty VM's 586 to 644 MB was not measured in phase 1d.

### 4. Freeze and thaw with three windows open (new disk, `rt-freeze3.sh`, `freeze3/`)

Settings, Settings search and `org.lineageos.lineageparts/.logo.PlatLogoActivity`, one VM, no spare. Mac `hostMemoryBytes`
at each step (`freeze3.txt`; Mac free 36 to 41 %, compressor 20 GB stored, tighter than the item 3 runs):

| Step | Mac, MB | Cgroup of `android` |
|---|---|---|
| Frozen, no app open, 115 s settle | 826 | 61 MB, 260 MB in zram swap |
| Running, three apps open, 75 s settle | 1,254 | 571 MB |
| Frozen, three windows open, 115 s settle | 816 | 100 MB, 562 MB in swap |

- Freeze command: 0.99 s. Thaw command: 0.03 s.
- Windows: three before the freeze, three while frozen (the compositor keeps them), three after the thaw
  (`tug app windows`: Settings, Settings Suggestions, LineageOS Settings, each 540x1200 points).
- Android's task order before and after the thaw was the same, `wm 51 49 50 | input 51 49 50 47 | focus 51`
  (`rt-order.sh` in `freeze3.txt`).
- Clicks after the thaw, through Stage, one in each window in turn and a fourth back in Settings: 4 of 4 landed in the
  window clicked (`clicks-check.txt`, from `rt-clicks.py` on `clicks-logcat-from-clicks.txt`). Each raise
  (`wm_focused_root_task`) came 2 to 26 ms before its press, and `input_focus` moved to the clicked app's window each
  time (`clicks-logcat.txt`, `clicks-order-after.txt`, `clicks-tasks.txt`). The first click opened a Settings sub page,
  as a click on "Network & internet" does.
- Frozen cost: three windows open (816 MB) is 10 MB under an idle frozen instance (826 MB) in the same VM, so open
  windows add nothing the Mac keeps. Against the empty VM of the same disk (644 MB), a frozen instance with three apps
  costs 172 MB and an idle frozen one 182 MB. That is above phase 1d's 118 to 129 MB, but the two measure different
  things: phase 1d took one running plus four frozen against one idle, divided by four, and this is one frozen instance
  over an empty VM, at 36 to 38 % free memory. The setup of phase 1d was not repeated on either disk, so the figure
  neither confirms nor breaks 118 to 129 MB.

### What this says

- Open time: no cost from freeform seen. Common case 0.40 to 0.41 s on both disks; the old disk also gave a fast
  0.29 to 0.31 s in 3 of 10 runs, the new disk in none of 5.
- Thaw, hand-out: no cost seen; thaw 0.47 against 0.50 s, hand-out 0.64 against 0.59 s (inside the spread).
- Idle memory: the new disk is about 27 MB over the old one with the Mac's state matched (109 MB against the first old
  sample, taken at a quieter Mac), with an 81 MB swing on the old disk alone. Not shown to be freeform.
- Freeze with three windows: works, 4 of 4 clicks land after the thaw, three windows open add no Mac memory over a
  frozen idle instance.

### Not run, and what broke

- More than 5 runs of the open time on the new disk; the cause of the old disk's fast runs.
- A frozen instance's cost on the old disk, and phase 1d's one running plus four frozen setup on either disk.
- Mains power: every run was on battery. Hand-out against phase 1d's 0.47 s is not like for like for that reason.
- Nothing broke in the instances. The dev home still has a running Linux machine `lx` (3 MB) and a stopped `fresh`
  instance from earlier phases; they were left alone. `rt-phase1d.sh cost`'s 30 s empty-VM sample is not reliable
  right after a boot (above), and `rt-swap-disk.sh | head` closes the pipe early; neither was fixed.
