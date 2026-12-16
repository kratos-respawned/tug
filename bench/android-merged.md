# Android on Tug, the merged branch

Branch `feat/android`, 2026-12-16, after the merges of the runtime (`898a275`), the Play services stub (`dbec271`)
and the GPU work (`b0aacaf`). Dev tugd with `TUG_HOME=~/.tug-android` (4 CPUs, 6,144 MiB, subnet 192.168.233.0,
`TUG_NO_WINDOW_HOSTS=1`), M4 Pro on mains power, sharing the Mac with the installed Tug and the `~/.tug-android-rt`
dev tugd. Every result below is from a run unless marked. Raw output was kept in the session scratchpad only.

## Build

All from the merged tree, `BUILD_CONTEXT=tug-android` (OrbStack was down), cargo from
`/opt/homebrew/opt/rustup/bin` (not `~/.cargo/bin`, which does not exist), `CARGO_BUILD_JOBS=4`.

| Part | How | Result |
|---|---|---|
| Kernel | `guest/kernel/build.sh`, then `build.sh gpu` | `Image` and `Image-gpu`, 6.18.66, with the blob alignment patch; `gpu` warns that `CONFIG_DRM` and `CONFIG_SOUND` from `tug.fragment` are overridden, as before |
| libkrun | `vendor/libkrun/build.sh` | 26 patches, 0026 included |
| GPU libkrun | `spike/gpu/build-libkrun.sh`, `SPIKE` and `OUT` on the GPU branch's scratch build (`.../scratchpad/gpu/spike/out-fork`) | Tug's 26 patches plus the steamac set, linked to the fork's virglrenderer |
| Play services | `guest/android/gms/build.sh`, with `build/android/framework`, `dexpatcher` and `gms-stub.jks` copied from `~/hehe/tug-android-gms/build/android` | patched `services.jar` (its dex files equal the gms branch's); the rebuilt `TugGms.apk` differed in bytes, so the committed one was kept |
| Agent, compositor, rootfs | `guest/agent/build.sh` (vet and tests pass), `guest/compositor/build.sh`, `guest/rootfs/build.sh` | rootfs with the merged agent and overlay |
| Mac side | `./build.sh` | tug, tugd, Tug VM, Tug Linux App |

`build/tug` holds the plain build. For Venus, `build/tug-gpu` is the same tugd with the GPU libkrun and
`Image-gpu`, started with `TUG_GPU=venus VKR_VULKAN_DRIVER=<out-fork>/lib/libvulkan_kosmickrisp.dylib`. The GPU
libkrun links virglrenderer from the session scratchpad, which a reboot can clear.

## Smoke test

- `tug android start`: boot to `sys.boot_completed` 11 s on an empty `/data`; Settings opened with `am start` (cold
  start 180 ms) and tugd reported its window (`tug app windows`: session s1, Settings, 540x1200, scale 2).
- Play services stub, in Tug's runtime: `GoogleApiAvailability` 0 SUCCESS. The token line did not show within the
  4 s I waited, so `getToken()` on the runtime is not checked. Under Waydroid on the same build
  (`spike/android/run.sh`) the check gave SUCCESS and the token `tug:dev.tug.gmstest:5a4df2db...`, as in
  `bench/android-gms.md`. The stub's process was still there 10 s after the calls (the gms branch saw it go after
  5 s); not looked into.
- ANGLE on Venus: `GPU=angle spike/android/run.sh` on `build/tug-gpu`, boot 17.85 s from `docker run`, first window
  17.95 s; SurfaceFlinger's GLES line: `ANGLE (Apple, Vulkan 1.4.357 (Virtio-GPU Venus (Apple M4 Pro) ...)),
  OpenGL ES 3.1.0 (ANGLE 2.1.20440 ...)`.

## Android from the DAX tree (`1787627`)

`sharedRoot` mounts the `android` share (`ro,dax=always`) at `/run/tug/android/tree` once and uses its `system` and
`vendor` folders as the overlay's lower layers; with no share, or one without both folders, it loop mounts the
images as before. The same tree as phase 1c (`spike/android/tree.sh`, owners and capabilities in xattrs).

Phase 1b's method: one instance started, 100 s idle, one `compact_memory`, 15 s, then tugd's `hostMemoryBytes`.
Both runs on the second or later boot of the same `/data`, the dev stack containers of phase 1c stopped, and with the
frozen spare the runtime boots behind every start (`android-slot1`, paused) in both. Empty VM: 497 MB.

| | Images (share folder renamed away) | DAX tree |
|---|---|---|
| Boot to `sys.boot_completed` | 10 s | 8 s |
| Mac (`hostMemoryBytes`) | 1,317 MB | 1,246 MB |
| VM used | 1,049 MB | 1,066 MB |
| Android's Used RAM | 526 MB | 451 MB |
| Guest `Cached` / `Mapped` | 352 / 322 MiB | 138 / 293 MiB |
| Load, Mac memory free | 5.87, 65 % | 4.07, 67 % |

One run each. The tree takes 214 MiB of page cache out of the guest and the Mac paid 71 MB less, against phase 1c's
115 to 215 MB on Waydroid. Phase 1c's gate (within 100 MB of guest used) is still missed: 180 MB apart.

Two instances on one tree: with `android2` started, the VM had one `android` virtio-fs mount (`dax=always`), and the
three runc containers (`android`, `android2` from the spare, and the next spare) had the same root overlay, whose
vendor layer is `/run/tug/android/tree/vendor`. Not measured: the cost of the second instance on the tree.

## tug android push (`e1b7040`)

`tug android push [<name>] <package> '<json>'` checks that the JSON is an object, sends it to tugd as an
`AndroidPush`, which passes it to the agent as one line (`android push {...}`). The agent starts or thaws the
instance, as `tug android shell` does, runs `am broadcast -n com.google.android.gms/dev.tug.gms.PushReceiver --es
package <package> --es message <json>` in it as root through `runc exec`, with no shell between, and prints the
stub's answer. Test app `dev.tug.gmstest` from the gms branch, installed with `pm install` through `tug android
shell`:

| Case | Result |
|---|---|
| App in the foreground, data with quotes and spaces | `sent to dev.tug.gmstest`, exit 0; the app logged `onMessageReceived ... {kind=fg, note=it's "quoted", with spaces}` |
| App process killed (`kill -9`, not force-stopped), notification message in `{"message": ...}` | `sent to dev.tug.gmstest`, exit 0; Android started the app's process for the broadcast, Firebase's service start was refused in the background and Firebase went on to the notification (`Missing Default Notification Channel metadata`). Whether the notification showed was not checked: the next step's force-stop cleared it |
| App force-stopped | `tug: push not sent: dev.tug.gmstest is force-stopped; open it once, then push again`, exit 1 |
| Not JSON | `tug: the message is not a JSON object: not json`, exit 1 |
| Unknown instance | `tug: no Android named nosuch`, exit 1 |

## What went wrong

- **adb went to another agent's Android.** The agent gives `android` the adb port 15565 in every Tug home, and the
  `~/.tug-android-rt` tugd already listened on it, so `tug android start` here ran `adb connect 127.0.0.1:15565` and
  reached the other agent's instance; this tugd's own forward was not listening. Before I saw it, my `adb` commands
  installed `dev.tug.gmstest` into that instance twice, granted it `POST_NOTIFICATIONS`, started and force-stopped
  it, ran `pm path`, `dumpsys` and `cmd package log-visibility`, and cleared its logcat several times. I did not undo
  it, so as not to touch it again; the test app is still installed there. What I first took for a Play services
  failure on the runtime (stubs invisible to apps) was that instance, not this build. Fix to decide: ports per Tug
  home, or tugd telling the agent when a port is taken.
- An app installed through that adb seemed to vanish after a restart; it was in the other instance all along.
- The first stub check on this build ran in that instance and is discarded; the results above are from
  `tug android shell` and `tug android push` only.

## Not done or not checked

- `getToken()` in Tug's runtime, and Firebase's notification for the killed-process push.
- The Mac cost of a second instance on the tree; both memory numbers are one run each.
- `templateDir` keys the golden `/data` on `images/*.json`; a home with the tree and no image JSON files keys it
  on nothing. Not hit here (the JSON files were written when the images were copied in); not fixed.
- The images on the data disk came from the `android-images` volume (phase 0's unzipped files of the newest feed
  releases); their checksums against the feed's zip checksums were not checked.
- Window hosts, Stage, GPU instances in Tug's runtime (`GPU=angle` ran under Waydroid only).
