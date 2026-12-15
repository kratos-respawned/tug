# Android on Tug, phase 1a: small Android, right windows

Branch `feat/android`, 2026-12-15. Plan: `research/android.md`, 2.7 and phase 1a. Same setup as phase 0
(`bench/android-spike.md`): Waydroid 1.6.3 in a privileged container on a hand-started dev tugd
(`TUG_HOME=~/.tug-android`, 4 CPUs, 6 GiB, `TUG_NO_WINDOW_HOSTS=1`), LineageOS 20 `arm64_only` images, M4 Pro on
mains power. Raw output in `bench/results/android-phase1a/`. The overlay that came out of it is in
`guest/android/` (README there).

## How it was measured

`spike/android/levers.sh` boots Android once per step, each step adding one lever on top of the last, and runs
`measure.sh`: idle 100 s after boot, then Settings opened through Waydroid and measured 60 s later, as phase 0 did.
Each of those is measured twice: as phase 0 did, and again 40 s after compacting the guest's memory
(`echo 1 > /proc/sys/vm/compact_memory`), see "Free memory that does not go back" below. Mac memory is
`hostMemoryBytes` from `tug status --json`; Used RAM is Android's `dumpsys meminfo`. No window host was open
during the sweep, so the numbers have no Mac window in them. The data volume carried over from step to step, so each
step's first boot rescanned the packages that changed.

## Memory, lever by lever

Each cell: Mac memory of the whole VM / Android's Used RAM, in MB. The VM before Android: 502 MB
(`mem-before-fresh`; phase 0: 482). Load is the Mac's 1-minute load average at that measurement.

| Step | Idle | Idle, compacted | Settings open | Settings, compacted | Load |
|---|---|---|---|---|---|
| Phase 0, stock at 3024x1898 | 1,658 / 986 | | 1,766 / | | 3.1 to 3.4 |
| 0 stock, 2880x1800 (`sweep-l0-stock`) | 2,007 / 1,055 | 2,091 / 1,063 | 1,889 / 1,174 | 1,743 / 1,082 | 2.1 to 2.6 |
| 1 phone display 1080x2400 at 420 | 2,271 / 999 | 1,896 / 937 | 1,938 / 1,000 | 1,815 / 969 | 3.6 to 6.7 |
| 2 no SystemUI | 1,453 / 696 | 1,502 / 706 | 1,510 / 798 | 1,466 / 780 | 2.8 to 4.1 |
| 3 empty home, no launcher3 | 1,531 / 679 | 1,544 / 684 | 1,530 / 770 | 1,423 / 720 | 3.0 to 6.2 |
| 4 46 apps removed, daemons stopped | 1,462 / 628 | 1,337 / 570 | 1,438 / 765 | 1,472 / 753 | 3.8 to 8.5 |
| 5 images on the data disk, cache dropped | 1,324 / 458 | 1,301 / 505 | 1,393 / 750 | 1,416 / 714 | 3.0 to 4.1 |

An earlier, interactive pass measured the same levers one boot each (`mem-l0-stock-*` to `mem-l2-nosysui-*`, and
`mem-l1q-wmsize-*` for a quick `wm size 1080x2400` / `wm density 420` on the running stock Android: Mac idle 1,913 to
1,588 MB, Used RAM 1,189 to 966 MB). Its Mac numbers swing by up to 500 MB from free memory not yet returned, which
is what led to the compacted column.

Read the Used RAM column for what each lever did: Android's own count is steady from run to run, the Mac's is not.
Used RAM went from 1,063 to 505 MB at idle (minus 52 percent). The Mac went from 2,091 to 1,301 MB compacted,
which is about 800 MB above the empty VM, against 1,176 MB in phase 0 and 1,589 MB in this sweep's stock step.

Which levers Android tolerated (all from runs):
- Phone display: yes. `wm size` works at once; the lasting way is `persist.waydroid.width`/`height` in points
  (Waydroid's `choose_width_height` in `wayland-hwc.cpp` multiplies them by the scale) and `ro.sf.lcd_density`.
- No SystemUI: yes, with one fix. Boot completed, but `boot_progress_enable_screen` to `sf_stop_bootanim` took
  exactly 30 s, waiting for the wallpaper SystemUI used to draw. `config_enableKeyguardService` does not exist in
  this framework (idmap2: "failed to find resource"); `config_checkWallpaperAtBoot` false in a static resource
  overlay on `/vendor/overlay` fixed it: boot back to 10.9 s from session start. Without SystemUI a permission prompt
  still showed (F-Droid's notification prompt, `GrantPermissionsActivity` focused, and as its own Mac window),
  apps started, and `cmd notification post` was accepted by `system_server`.
- Empty home: yes. `dev.tug.home` resolves as home, launcher3 gone, boot 10.9 s. Its first boot after the change
  took 81 s from session start (package rescan and compilation); the next boots took 11 s.
- Daemons: stopping the vibrator and light HALs broke boot: `system_server` blocked in
  `VibratorManagerService.nativeGetVibratorIds` and its watchdog killed it after 60 s, in a loop. Both are kept.
  Everything else in `tug.rc` and the 46 removed apps booted in 11.1 s; adb, `pm install`, Settings, F-Droid and the
  permission prompt worked. `com.android.phone` and `com.android.se`, which `pm disable` could not keep off in phase
  0, are gone; persistent processes are `system` and `networkstack` only. `mediadrm` comes back after `stop` at boot
  completion; statsd, traced and mdnsd stay off.
- Data disk: yes, booted in 11.1 s from a Docker volume.

The floor, idle, step 5 (`mem-sweep-l5-datadisk-idle-compact`), biggest first by PSS: `system_server` 95 MB,
SurfaceFlinger 89 MB, the empty home 48 MB, the media provider 36 MB, Settings 20 MB (cached), the composer 16 MB,
F-Droid 15 MB (cached), networkstack 15 MB, permission controller 11 MB, acore 8 MB, then small ones. In the VM:
AnonPages 455 MB, page cache about 210 to 420 MB, Slab 65 MB, PageTables 28 MB. So what still sits above the app
is, in order: the guest's page cache of the Android images (it grows back after the drop as Android reads), then
`system_server` and SurfaceFlinger (Android's floor), then the home (48 MB for a window that never draws: an
activity process costs that much before it draws anything) and cached processes that lmkd keeps because 6 GB is free.
With Settings open, Settings itself is 118 MB PSS and the composer grows to 61 MB.

The plan's 400 MB target over Tug alone is not met: about 800 MB at idle after compaction. Android's own share is
about 500 MB; the other 300 MB is the guest's page cache and kernel memory.

## Windows

With the phone display, the `pc` feature removed (empty `hidden_xml/pc.xml` in the overlay, which Waydroid's
`init.waydroid.rc` binds over `permissions/pc.xml` in multi-window mode) and no SystemUI, each Android task is
fullscreen on a 1080x2400 display. Waydroid's composer makes one toplevel per task, sized to the display
(`xdg_surface_set_window_geometry(0, 0, width, height)`, `wayland-hwc.cpp`), so each Mac window is now 540x1200
points, the task fills it, with no caption bar and no padding (`settings-phone-window.png`). That needed no change
in Tug's compositor.

From Stage, on the host copy (run):
- Settings in a 540x1200 window, no Android caption, nothing around it.
- The first click, with no hover before it, opened "Network & internet" where it was aimed. Before the compositor
  fix it did nothing (landed at 0,0). Cause, from reading `wayland-hwc.cpp`: `pointer_handle_enter` ignores the
  position and only `pointer_handle_motion` moves Android's pointer, while Smithay sends `enter` and no `motion` when
  the pointer first reaches a surface. Fixed in Tug: the compositor sends a motion right after an enter (`9c4ffc1`).
- Typing: a click in Settings search and a `w` key press put "w" in the field and listed results, with LatinIME
  removed. No input method window opened, because there is no input method.
- Title changes: opening sub-pages and search within Settings kept one Mac window. Waydroid sets the title once, from
  the app's label, when it makes the toplevel. Phase 0's new windows most likely came from Waydroid dropping and recreating a
  task's toplevel when its layers went missing for a frame (`cleanup_stale_windows` in `multi-window.cpp`, read, not
  traced). A task that comes back on top gets a new Mac window id.
- Opened and force-stopped Settings five times in 2 s, then opened it: one Mac window, host alive.

What broke (run), not fixed:
- Several apps at once: opening F-Droid closed Settings' Mac window. A fullscreen task hides the one below it, its
  layers stop, and Waydroid's composer drops that toplevel. Each app keeps its window only while it is on top. A fix
  needs tasks that stay visible side by side: freeform tasks (which bring back Android's caption, drawn by the
  framework in freeform mode), or one virtual display per task. Not small; left for phase 2.
- The empty home showed as a white Mac window titled "Home" when no app was open, because the composer reads
  `waydroid.blacklist_apps` once at start, before Android sets it to the home app. `waydroid.blacklist_apps=dev.tug.home`
  in `props` sets it before the composer starts; that fix was in the sweep's boots but was not checked through Stage
  after it went in.
- Transparent parts of an Android window show white on the Mac: the permission prompt's window was white around the
  dialog (seen in Stage, screenshot not saved). Waydroid's toplevel asks for server-side
  decoration, and the host gives those windows an opaque background (`WindowHost.swift`, read, not changed).

Scrolling, Settings at 1080x2400, `cpu.py` with `input swipe` from adb, 10 s (`cpu.jsonl`, load 3.1 to 3.6):

| | fps at the host | window host | tugd (the VM) | compositor | surfaceflinger | composer |
|---|---|---|---|---|---|---|
| Idle | 0.0 | 0.0% | 9.2% | 0.0% | 0.0% | 0.2% |
| Scrolling, two rounds | 50.5, 50.6 | 5.6%, 5.7% | 163%, 168% | 17.4%, 17.8% | 2.1%, 2.2% | 2.6%, 2.7% |

Frame rate is the same as phase 0's 51 fps at 3024x1898, with less work in the compositor (17% against 25%). The
display size was not what held it at 51 fps; I did not find what does.

## Free memory that does not go back

After Android's boot the Mac kept paying for memory the guest had already freed: at one point 2,168 MB on the Mac with
4,757 MB free in a 6 GB guest. One `echo 1 > /proc/sys/vm/compact_memory` brought it to 1,657 MB within 45 s
(run). The free memory lay in pieces smaller than the 128 KiB blocks that go back to the Mac. `tug-agent` compacts
on its own (`memory.go`, `returnFreeMemory`), but only when the scattered amount has grown 64 MB past what the last
run left, and a run during Android's boot, which cannot move what boot holds, sets that mark high (from reading the
code, not traced). Worth fixing in phase 1b: compact again once Android is idle after boot.

Lever 5 (images in a Docker volume, page cache dropped after boot) cut the guest's page cache from 392 to 214 MB
right after the drop, but it was back at 421 MB 140 s later, as Android read its images again. The Mac paid 36 MB
less than step 4, inside the noise. Dropping the cache once is not enough; phase 1b should drop it again after the
first app opens, or leave it to the agent's minute loop, which drops cache nothing maps when disk and binds are
quiet.

Boot from session start to `sys.boot_completed`: 10.8 to 12.1 s at every step, against 12.0 to 14.9 s in phase 0,
except the first boot after changing launcher (81 s).

## Not tested

- Stage cannot test the title bar band, real pointer drags, resize by dragging or hover feedback; none of them was
  tested.
- Typing with a real keyboard; Stage's `press` sent real key codes and typing worked without any input method.
- Clipboard, sound (off), a trackpad scroll. The scroll test uses Android's `input swipe` from adb, as phase 0.
- Apps that call the input method themselves, with LatinIME removed.
- A very long app title: Waydroid sets a window's title once, from the app's label, and no installed app has a long
  label. Not tried.
