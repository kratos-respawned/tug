# Android phase 4, first batch: clipboard, Mac keys, trackpad, transparent windows

Branch `feat/android-runtime`, 2026-12-18. Dev tugd with `TUG_HOME=~/.tug-android-rt` (4 CPUs, 5,120 MiB,
`TUG_NO_WINDOW_HOSTS=1`), M4 Pro. Window host `build/rt-host/Tug Linux App RT.app` with the new host binary, opened
through Stage on its hidden desk. The root disk was rebuilt from this branch (agent, compositor, `tug-apps.jar`) and
the dev tugd restarted on it with `spike/android/rt-swap-disk.sh new`. Raw files and screenshots in
`bench/results/android-phase4/`. Every result is from a run unless marked.

## 1. Clipboard both ways: works, nothing built

The image's composer (`hwcomposer.waydroid.so`, vendor build of 2026-10-22) already carries Waydroid's clipboard HAL:
`vendor.waydroid.clipboard@1.0::IWaydroidClipboard` registers at boot and Android's `ClipboardService` binds it
(logcat at boot). The HAL is a plain `wl_data_device` client, so it meets the compositor's existing clipboard bridge to
the host's `Clipboard.swift`, and text crosses both ways with no change.

- Android to Mac: "hello" typed in Settings search, then Cmd+A, Cmd+C. Stage: `The app copied "hello"`
  (`clip-android-to-mac.txt`). Cmd+X on "from mac 42" also reached the Mac clipboard.
- Mac to Android: Stage's clipboard set to "from mac 42", then Cmd+A, Cmd+V in the search field: the field shows
  "from mac 42" (`clip-mac-to-android.png`).
- Images: not tried. The HAL offers and reads text MIME types only, so an image does not cross.
- Not checked: a copy made with Android's own long-press menu, and a paste into another Mac app than Stage's
  clipboard reader. Both use the same HAL and host path as the keys above.

## 2. Mac keys and shortcuts

### Cmd+C, Cmd+V, Cmd+X, Cmd+A, Cmd+Z: work, nothing built

Cmd reaches the guest as Ctrl (the host's `appKeys` default), and Android's text fields take Ctrl+A, C, V, X and Z.
Runs in the search field: Cmd+A then Cmd+C copied (above), Cmd+X cut the text (`keys-cmd-x.png`, empty field),
Cmd+Z brought it back (`keys-cmd-z.png`).

### Cmd+W closes the Android window: works, built

`KeyTranslator` keeps Cmd+W for the Mac when the key window's toplevel has a Waydroid app id (`waydroid.`), so the
Window > Close item gets it and asks the app to close that window. In Linux windows Cmd+W still goes to the app as
Ctrl+W. Unit test in `KeyCodesTests` for both. Run: Settings open, click in it, Cmd+W: the Mac window went away and
Android removed the task (`wm_finish_activity ... remove-task`, `wm_task_removed`), the search window stayed
(`keys-cmd-w-android.txt`).

### Cmd+Q quits that app's window: works, nothing built

A host that claims one app id (as every Android launcher does) asks its own windows to close on Quit. Run with a host
claiming `waydroid.com.android.settings`: Cmd+Q removed the Settings task, the host exited, and the search window of
the other host stayed (`keys-cmd-q-android.txt`). Quit in a host with no claim closes every Android window of the
session, as before.

### Mac keyboard layout: works for letters and shifted signs, built

Android ignores the xkb keymap the compositor sends. Waydroid's composer turns the keymap's name into the property
`waydroid.keyboard_layout`, which Waydroid's `InputManagerService` reads once in `systemRunning` and only as
`keyboard_layout_<first word>` ("english" for any English layout, which Android does not have). So the layout is
now set by the agent: each host's `hello` carries the Mac's layout as xkb names; for an Android session the agent maps
them to one of Android's own layouts (`guest/agent/android/keyboard.go`) and runs the helper
`dev.tug.apps.Apps keyboard <layout>`, which calls `InputManager.addKeyboardLayoutForInputDevice` and
`setCurrentKeyboardLayoutForInputDevice` for every alphabetic keyboard, as Settings > Physical keyboard does. Once
per layout and instance boot, after boot completes.

- The helper with `german`, by hand: y, z, `;`, `[`, `-`, Shift+2 typed "zyöüß\"" in the search field, the German
  positions (`layout-german-by-hand.png`).
- Through the agent: with German left set from that run, a new host attached (the Mac's layout is US here); the
  agent set `keyboard_layout_english_us` and y, z, `;` typed "yz;" (`layout-us-from-agent.png`).
- Limits: Android's layouts are PC layouts, so letters, digits and shifted signs match the Mac, and characters made
  with Option mostly do not (Mac German makes @ with Option+L, Android's German with AltGr+Q). A change of input
  source while a host runs is not followed, for Linux apps either: the host sends its layout once, at attach.
- Needs the user's hands: Stage cannot change the Mac's input source. Steps: switch the Mac to German (or French), quit
  every Android window, open Settings from its launcher, open search and type `y z ; [`. Expected "z y ö ü"; for French,
  "w" where `z` is.

## 3. Trackpad

### Two-finger scroll, with momentum: works, built

Waydroid's composer turns `wl_pointer.axis` into whole `REL_WHEEL` steps (value / 10, 64 dp per step in Android), so
a trackpad scrolled in jumps. In an Android session the seat now has a touch device (the agent starts the compositor
with `TUG_ANDROID=1`), and a scroll that is not from a wheel becomes one finger dragged on Android: down at the
pointer on the first event, moved by the scroll's deltas, lifted at the end of the gesture or at the Mac's first
momentum event. Android then scrolls and flings from the finger's speed as on a phone, so the momentum is Android's.
A finger that would leave the window is lifted and put down again where it started; one still for 250 ms is lifted
(for devices that send precise scrolls without phases). A mouse wheel keeps the wheel path.

- Stage scrolls by lines without phases, so the runs used a new debug socket command, `swipe`, which posts pixel
  scroll events with macOS's phases and momentum phases through the host's own `Input.scroll`.
- 300 points up, no momentum: the list moved (`scroll-0-before.jpg`, `scroll-1-swipe-300.jpg`).
- 200 points up with 20 momentum events, captured every 120 ms (`scroll-momentum-burst.jpg`): the list follows the
  finger, then keeps going and slows to a stop over about 500 ms, Android's fling.
- The row under the finger shows its pressed colour for a frame or two at the start, as on a phone.
- Needs the user's hands: a real trackpad. Steps: open Settings from its launcher, scroll the list with two fingers
  slowly, then flick. Expected: it follows the fingers and keeps going after a flick; a slow stop does not fling.

### Scroll and hover over a window behind: works for scroll, hover built but not checked by a run

- Scroll: the finger's first touch raises the window's app the way a click does (phase 2's focus rule). Run with
  Settings behind and Settings search the key window and Android's top app: a swipe on Settings raised it
  (`wm_task_to_front`, `setFocusedTask`, input focus to Settings) and scrolled it (`scroll-behind.txt`,
  `scroll-behind-settings.jpg`).
- Keys after that: a key to an Android window that does not hold the compositor's keyboard focus gives it the focus
  first, so the key window's app is raised again. Typing "key" in the search window after the swipe on Settings:
  focus went back to search 26 ms after the raise, and "ey" arrived; the first key, "k", was lost
  (`keys-after-scroll-behind.png`). Android moves its input focus a few ms after `setFocusedTask` returns, and phase 2's
  wait (`syncInputTransactions`) covers the window order, not the focus. Not fixed.
- Hover: the pointer now stays out of Waydroid over an Android window whose app does not hold the keyboard, so
  Android's top app gets no hover at the wrong place; a click or scroll sends the motion again after the raise. Built;
  `dumpsys input` does not show the pointer position, so no run shows it.

### Pinch: two fingers reach Android, zoom not seen

The host sends `magnify` events as the new `pinch` message; the compositor puts two touches 160 points apart around
the pointer and moves them apart or together by each magnification. Through the debug socket's `pinch` (2x in 200
steps) on Settings, Android had two touches at x 334 and 744 px, spreading, and none after the end
(`pinch-two-fingers.txt`). The image has no app that zooms (no browser, maps or gallery), so a zoom was not seen.
Needs the user's hands: a real pinch in an app that zooms, after installing one with `adb install`.

## 4. Transparent parts of Android windows: not white on the current host

The cause guessed in phase 2 is wrong: Waydroid's 1x1 root buffer in multi-window mode is fully transparent
(`color_transparent` in `modes/multi-window.cpp`, read in `android_hardware_waydroid` lineage-20), and the host
already gives Android windows a clear, non-opaque background. With the volume panel open (`am start -a
android.settings.panel.action.VOLUME`), Stage's pixel read at 270,200 above the panel gives alpha 0, and over a red
backdrop the area shows red (`transparent-red-backdrop.jpg`). The white is what a capture with nothing behind the
window shows (`transparent-before.jpg`, Stage's plain screenshot); phase 1a saw white when the host still gave windows
an opaque background. Nothing changed. Needs the user's hands: on the real screen the area should show what is behind
the window; also check whether a click there reaches Android (Android closes the panel) or passes to the window
behind, which Stage cannot tell.

## Linux apps

Foot in the Alpine machine `lx`, through a launcher copy with the new host binary (`FootNew.app`), and the old
launcher for comparison:
- Cmd+W in Foot still deletes the last word (Ctrl+W in the shell) and the window stays (`linux-foot-cmd-w.png`).
- Scroll by 10 lines scrolled Foot's scrollback the same with the old and the new host
  (`linux-foot-scroll-old-host.png`, `linux-foot-scroll-new-host.png`).
- Clipboard: no code changed on that path. A Ctrl+Shift+V in Foot pasted the Mac's clipboard (the screenshot was
  dropped, it showed the user's own clipboard).
- Seen, not explained: in a host that claimed `foot` and took over an open Foot window from its launcher host, Stage's
  scroll did nothing (`linux-foot-scroll-claimed-host.png`). Not tried with the old binary in that setup, so not known
  whether it is new; claiming a Linux app id is not something a launcher does.

## Tests

- `swift test`: every test passed in this run, including the new Cmd+W one (the known `PortForwardsTests` failure did
  not show).
- Agent: `go vet` and `go test ./...` passed in `guest/agent/build.sh`.
- Compositor: built in `guest/compositor/build.sh`; its Rust tests were not run.

## Not done

- The first key after a raise can be lost (above).
- Hover over a window behind: not checked by a run.
- Pinch zoom in a real app; images on the clipboard; non-US layouts from a real input source; a real trackpad.

# Second batch: focus, resize, sound, APK drop, /Users, URLs

Same dev tugd, 2026-12-18. The root disk is batch one's with two files written in place by the new
`spike/android/rt-patch-rootfs.sh` (debugfs in an OrbStack container, no package downloads): the new agent and the
new patched `services.jar`. The compositor did not change. Window host: `build/rt-host/Tug Linux App RT.app` with the
new host binary, through Stage. Raw files in `bench/results/android-phase4/`.

## 1. First key after a raise: works, built

Android moves key focus 3 to 34 ms after the raise: the window manager asks for it, SurfaceFlinger
hands the request to the input dispatcher on its own schedule, and phase 2's `syncInputTransactions` waits for the
window list only. The patched `services.jar` now also wraps `WindowManagerService.reportFocusChanged`, where the
dispatcher reports each focus change, and `setFocusedTask` returns only once the reported focus is the window the
window manager chose (polled every 2 ms, at most 200 ms). Waydroid sends the key after that call on the same thread,
so it lands in the raised app. Nothing changed for Linux sessions; the compositor is as it was.

Run (`keys-after-raise-10-tries.txt`, `.png`, `-start.png`): Settings and Settings search open, search the key window.
Ten times: a swipe on Settings raises it in Android, then two letters and a space go to the search window, which
raises search again. The field reads "ab cd ef gh ij kl mn op qr st": 10 of 10, no first letter lost. The log shows
ten raises of search, each with its focus arriving 3 to 34 ms later (28, 11, 9, 13, 20, 8, 18, 5, 3 and 34 ms). Batch one's lost key was one run on the old jar; the old
jar was not run again today, so there is no side-by-side count.

## 2. Window resize: not built, choice written down

Checked on the running instance:
- Waydroid's composer gives every task's Mac window a root surface the size of the whole display and places the task's
  layers on it (`apply_hwc_layer_to_window`, `wayland-hwc.cpp`). An `xdg_toplevel.configure` with a size changes the
  display itself and replugs it, for every app.
- `am task resize 53 0 0 1080 1400` on Settings' freeform task works in Android: the task's bounds become
  1080x1400 px and Settings lays out at 700 points high. The Mac window stays 540x1200, with nothing below 700 points
  (`resize-task-1400px-window-stays.jpg`).

So the route is per-task bounds inside the shared display, not the display following the window
(`research/android.md`, phase 4). What it still needs:
1. The compositor sizes a Waydroid window by the union of its layer subsurfaces instead of the root surface, so the
   Mac window follows the task.
2. A configure from the host for a Waydroid window becomes an agent request, `am task resize` (or
   `ActivityTaskManager.resizeTask` in the helper, which avoids the 0.3 to 0.9 s of starting `am`) on that app's top
   task, sent at the end of a live resize and never to Waydroid.
3. Sizes wider than the phone need a wider display: today the display is 1080x2400 px, so a task can only shrink.
   A larger display costs SurfaceFlinger bigger client buffers; not measured.
Not built in this batch: the turn budget went to the other five items.

## 3. Sound out: works, built

Waydroid's audio HAL is ALSA's PulseAudio plugin and looks for the server in `waydroid.pulse_runtime_path`, which
the agent already set to `/run/xdg/pulse`; nothing was there. The Android bundle now binds the VM's PulseAudio client
folder (the one machines get) at that path. No HAL or image change.

Run (`sound-out.txt`): a 4 s DTMF tone from `ToneGenerator` on the music stream, played by a small test class run with
`app_process` (`Tone.java`, kept out of git). During it the VM's PulseAudio lists sink `mac` RUNNING with one sink
input, `application.name = "Waydroid"`, process `threaded-ml` as user `system`, 48 kHz stereo s16le. Three seconds
after, the stream is gone and `mac` is SUSPENDED, so the Mac's audio engine stops as for Linux apps. A first run with
the socket hard-linked by hand gave the same (`sound-hand-linked.txt`).

Needs the user's ears: Stage cannot hear. Steps: open any Android app that makes sound (Settings > Sound > Ringtone
preview), and check it plays from the Mac's speakers.

## 4. Drag an APK onto an Android window: works, built

The host takes a drag whose files are all APKs in `/Users` over an Android window itself, since Android's windows take
no drops: on drop it asks tugd for `android install <session> <file URL>`, and the agent finds the session's instance
and streams the file to `cmd package install -S <size>`, as `adb install` does. A failure shows an alert with the
package manager's answer; success is the launcher appearing through phase 2's watch. Every other drag goes to the
guest as before.

Run (`apk-drop.txt`): `build/android/linktest.apk` (a code-free test APK, `spike/android/linktest/`) dragged onto
Settings through the host's debug socket `drag`, which calls the same `SurfaceView` drag methods AppKit calls.
`dropped: true`, `pm` lists `dev.tug.linktest`, and `Link test.app` was in `Tug Apps` 2.3 s after the drag started.
A text file dragged over the same window still goes to the guest.

Needs the user's hands: a real drag from Finder. Steps: drag an `.apk` from Downloads onto any Android window; its
launcher should appear in `~/Applications/Tug Apps` within a few seconds. Expected limit: an APK outside `/Users` (a
mounted disk) is refused, as for Linux drops.

## 5. `/Users` in Android: works read-only, built

The bundle binds the VM's `/Users` at `/mnt_extra/mac`, read-only, nosuid, nodev, noexec. Why there: Android's init
mounts its own tmpfs on `/mnt` and `/storage` after the container starts, which hides a bind at `/mnt/mac`, and a
folder under `/sdcard` would have the media scanner index the Mac's home. `/mnt_extra` is the container's own tmpfs,
already in every app's mount namespace.

Run (`users-in-android.txt`): `ls` and `head` read the Mac's files as root; `touch` fails with "Read-only file
system". Limit: the share shows the Mac user's folders as uid 0 with mode 700, so `adb shell` and root read them, and
apps (uid 10000 and up) read only what is world-readable on the Mac. Not tried: a file picker in an app.

## 6. `tug android open <url>`: works, built

`tug android open [<instance>] <url>` runs `am start -a android.intent.action.VIEW -d <url>` in the instance, starting
or thawing it first. Spaces become `%20`. Run (`open-url.txt`):
- The image has no browser or other app for http, https, geo or content URLs: each exits 1 with
  `tug: no app in Android android opens <url>`.
- With `linktest.apk` installed (it takes https), `tug android open "https://example.com/a b"` printed
  `opened https://example.com/a%20b`, Android created its activity for the URL, and a "Link test" window joined the
  session.

## Linux apps

- Drops: a host change. Foot in the Alpine machine `lx` with the new host: an APK and a text file dragged over it
  both reach the guest as files, as before (`linux-foot-drag.txt`; drop false, so nothing went into the shell).
- The agent's machine bundle and the compositor did not change; the PulseAudio bind is in the Android bundle only.

## Tests

- `swift test`: every test passed; the request coding test now covers `view` and `install`.
- Agent: `go vet` and `go test ./...` passed in `guest/agent/build.sh`.
- Compositor: not changed, its tests not run.
