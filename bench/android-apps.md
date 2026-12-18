# Android app faults from daily use (2026-12-18)

Dev tugd in `~/.tug-android-rt` (4 CPUs, 5,120 MiB), on battery (62 % to 59 %), load 4 to 4.5 from other dev VMs.
Windows only through Stage. Raw files in `bench/results/android-apps/`.

## 1. A Dock icon that does nothing

Cause: Android removes an app's task when its window closes (`wm_task_removed`), and the window host then had no
window and nothing that would run `am start` again. Cmd-Tab, a Dock click or the Tug app's grid only activated it.

Decision: a host that claims an Android app id quits 1 s after its last window goes, like a phone app that is gone
from Recents, and like the emulator. The 1 s lets an app swap one task's window for the next; PagarBook's splash hands
over inside one task, and its host stayed up through it. Linux hosts keep their windows' behaviour (a Linux program
may open another window). Cmd+Q still quits.

A host that is up with no window (inside the 1 s, or an app whose start failed) runs the app's activity again on a
reopen event (Dock click, launcher, `NSWorkspace.openApplication` as the Tug app's grid does) and, once it has shown a
window, on activation (Cmd-Tab, Hop).

Runs:
- Cmd+W on Settings: the host exited about 1 s later. `am force-stop`: the same. Cmd+Q: quit.
- Task removed, then the Dock's reopen event to that one process 0.25 s later: the host stayed and Settings came
  back in it (`reopen-in-grace.txt`, `reopen-settings.jpg`).
- Task removed, then `NSWorkspace.openApplication` on the running host's bundle: the same process got it and Settings
  came back (`reopen-nsworkspace.txt`, `reopen-nsworkspace.jpg`). The grid's own tile was not clicked: LaunchServices
  would have started a host outside Stage, on the user's screen.

## 2. Slow opens and the 90 s churn

Cause: Waydroid's vendor manifest declares `android.hardware.media.omx@1.0` (IOmx, IOmxStore), but the image has no
OMX service. A declared HIDL service is waited for without end, so `mediaserver` and every `MediaCodecList` lookup
(MediaProvider's `onCreate` via `MediaCodec.createDecoderByType`) hung: `HidlServiceManagement: Waited one second for
...IOmxStore/default` 442 times in the first minute, and `ANR in com.android.providers.media.module` (`before-anr.txt`).

Fix: `guest/android/overlay/vendor/etc/vintf/manifest.xml` is the image's manifest without that HAL. The lookup now
fails at once (`Cannot find an IOmxStore service`, `ignored failed builder`) and Codec2's software codecs
(`media.swcodec`) serve the list. After 6 min up: 0 ANRs (`after-anr.txt`). The copy follows this image's manifest; a
new vendor image needs it made again.

The second cost was PagarBook itself: Android skips dexopt when it installs a debuggable app, so the debug build
ran `run-from-apk` and checked its 180 MB of code at every cold start (`install-dexopt.txt`). The agent now runs
`cmd package compile -m verify` for every launcher app after each app refresh; it keeps the app debuggable and skips
apps compiled already (26 ms). After `adb install` the app was `verify` within 6 s (`install-verify-after.txt`).

Open times, Android's own (`am start -W` TotalTime, cold, 5 runs, ms):

| App | Before | After the manifest | After verify |
|---|---|---|---|
| Settings | 234, 239, 263, 241, 239 | 281, 238, 231, 227, 232 | (system app, already compiled) |
| PagarBook debug | 1114, 1120, 1118, 1185, 1124 | 1205, 1099, 1119, 1105, 1098 | 309, 290, 303, 385, 265 |

The manifest fix stopped the ANRs but did not change a single open (`am-start-before.txt`, `am-start-after.txt`).
Verify cut PagarBook's open from 1.12 s to 0.30 s (`am-start-pagarbook-compiled.txt`).

Launcher to first Mac window, from the host's own log (main to first window; Stage runs, so a launch is not a click):
- Settings: before 369, 468, 411, 456, 446 ms; after 600, 491, 461 ms.
- PagarBook: before 1,345 ms cold; after 374, 541, 534, 553, 554 ms.
Several runs were cut short by the next run's host taking the claim, so the counts are not 5 each.

Where the time goes (after):
- macOS before the host's `main`: 320 to 540 ms the first time a launcher binary runs (a new binary), 22 to 28 ms after.
- Host `main` to the open request's answer (tugd and the agent): 85 to 125 ms. Hello with the claim: 5 ms later.
- `am start` in the instance: 20 to 60 ms (`am-start-cost.txt`).
- The app to its first frame: Settings 230 ms, PagarBook 300 ms (1,100 ms before verify).
- First frame to the Mac window: the rest, about 100 ms.

## 3. The spare's session name

Cause: the window session of an Android instance takes its name from the template armed for the instance's slot.
Handing out the spare renamed the instance, not that template or the live session, so `work` kept session `.spare`
and `android open work ...` found no session (`spare-before.txt`).

Fix: `gui.RenameAndroid` renames the live session and the armed template when the spare is handed out, and arming a
slot again takes the new instance's name (a deleted instance's slot is reused). After: `throwaway` got session s3
under its own name and its Settings launcher opened a window (`spare-after.txt`, `spare-handout-settings.jpg`).

## 4. Deleting an instance

`tug android delete <name>` stops the instance, removes its folder (its /data and so its slot, address and adb port)
and its launchers, and prints the titles of the windows it closed. It refuses `android` while one of its windows is
open, and never touches the images or the spare (`.spare` is not a name the request takes). The Tug app has Delete…
in the Android table's context menu and a trash button in the detail header, with the same confirmation as machines.

Runs: `delete throwaway` with its Settings open printed `deleted throwaway, closing Settings` and the host quit;
`delete .spare` and `delete nosuch` exit 1; `delete android` with Settings open: `close the windows of android first`
(`delete-cli.txt`, `delete-default-refused.txt`). In the Tug app through Stage: context menu, Delete…, Delete removed
`throwaway2` and its launchers (`delete-app.txt`, `delete-app-confirm.jpg`, `delete-app-done.jpg`). The next
instance took the freed slot (port 15569).

## Not done

- The Tug app grid's tile was not clicked through Stage (see 1).
- Handing out the spare restarted the `android` instance's window session (s1 became s5, then s4 became s4 again
  after a later hand-out); this happened with the old agent too and was not looked into. Windows of that instance
  may close when a new instance is made.
- A stopped or deleted instance's session stays in `tug app windows` for a while, as before.
- The open time from a real click, Dock to window, was not measured: Stage starts the process itself.
