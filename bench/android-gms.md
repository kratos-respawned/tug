# Android on Tug, phase 3: Google Play services as a stub

Branch `feat/android-gms`, 2026-12-15. Plan: `research/android.md`, 2.5, 2.8 and phase 3. Same setup as phase 1a: Waydroid 1.6.3 in a privileged container on a hand-started dev tugd (`TUG_HOME=~/.tug-android-gms`, 4 CPUs, 4 GiB, subnet 192.168.235.0, `TUG_NO_WINDOW_HOSTS=1`), LineageOS 20 `arm64_only`, phase 1a's overlay, adb on the Mac's port 15575. M4 Pro on mains power. No window was opened. Raw output in `bench/results/android-gms/`; the code is in `guest/android/gms/`.

## What an app sees

An app built with the real Firebase and Play services libraries (`firebase-messaging` 24.0.0 from BoM 33.1.2, `play-services-base` 18.5.0) gets these results on this Android. All from runs (`check4.txt`):

| Call | Result |
|---|---|
| `GoogleApiAvailability.isGooglePlayServicesAvailable()` | `0 SUCCESS` |
| `FirebaseMessaging.getInstance().getToken()` | `tug:dev.tug.gmstest:5a4df2db5a2dfb80047eabb6419ab075`, the same on every run and after `pm clear`; `onNewToken` gets it too |
| `push.sh` with the app in front | `onMessageReceived` with the `data`, for data and for notification messages |
| `push.sh` with the app in the background, its process killed (not force-stopped) | Firebase starts the app and `onMessageReceived` gets the `data`; a `notification` message shows in `dumpsys notification` as `android.title=Background title`, `android.text=Background body`, channel `fcm_fallback_notification_channel`, posted by Firebase itself |
| `push.sh` with the app in the background, process alive | the notification shows, as above |
| `push.sh` to a force-stopped app | nothing is sent; `push.sh` prints `push not sent: dev.tug.gmstest is force-stopped; open it once, then push again` and exits 1. Real FCM does not wake a force-stopped app either |
| `LocationServices...getLastLocation()` | fails: `ApiException: 17: API: LocationServices.API is not available on this device`, `API_UNAVAILABLE` |
| `MapsInitializer.initialize()` | throws `IllegalStateException: Unable to find dynamic class com.google.android.gms.maps.internal.CreatorImpl`. A `MapView` or `SupportMapFragment` loads the same class, so an app that shows a map most likely crashes; that part is from reading, not run |

The Firebase project is made up: `FirebaseOptions` with values in the formats Firebase checks (`TestApp.java`). The token path works without a real project because Firebase only logs `Failed to get FIS auth token` when Firebase Installations cannot reach Google, and still asks Play services for the token.

## Signature spoofing

Android 13 has no spoofing, so `services.jar` is patched. `gms/build.sh` takes the image's own jar (`gms/extract-framework.sh` copies it out of `system.img` through a container on the dev engine), and DexPatcher 1.8.0-beta1 wraps `ComputerEngine.generatePackageInfo` (`gms/spoof/patch/.../ComputerEngine.java`, after haruka's patch for Android 14): when the caller asked for signatures (`GET_SIGNATURES` or `GET_SIGNING_CERTIFICATES`), the package carries `fake-signature` meta-data, and its own uid holds `android.permission.FAKE_PACKAGE_SIGNATURE`, the package's `signatures` and `signingInfo` become the certificate in that meta-data. A package can only fake its own signature, because the value comes from its own manifest. The jar's dex files are stored and 4-byte aligned like the original. The image's precompiled `oat/arm64/services.{odex,vdex,art}` would not match the new dex, so `guest/android/remove` hides them with whiteouts, and system_server runs `services.jar` from the jar.

The permission is declared by the stub, `signature|privileged`, so only privileged system apps and apps signed with the stub's key get it. The stubs are signed with a key of their own (`build/android/gms-stub.jks`, made by `build.sh`). The first build signed them with the Mac's debug key, and then a debug-signed test app (`dev.tug.spooftest`) got the permission through the signature half and passed as Google-signed. With the stub's own key:

| Package | `FAKE_PACKAGE_SIGNATURE` | SHA-256 of the certificate Android reports |
|---|---|---|
| `com.google.android.gms` (stub, privileged) | granted | `f0fd6c5b...60db83`, Google's |
| `com.android.vending` (stub, privileged) | granted | `f0fd6c5b...60db83`, Google's |
| `dev.tug.spooftest` (debug-signed, asks to spoof) | `granted=false` | `bdf7929d...bedf1ad`, its own |

Android booted with the patched jar in every run (boot 19 to 21 s from `docker run`, 11 to 13 s from session start, as in phase 1a), and `pm list permissions` shows `android.permission.FAKE_PACKAGE_SIGNATURE` and `com.google.android.c2dm.permission.SEND` (`device.txt`).

`ro.build.tags` is `test-keys` (`ro.build.type` `userdebug`). The platform certificate (`framework-res.apk`) is AOSP's public test key: SHA-256 `c8a2e9bc...192ab8`, equal to `build/target/product/security/platform.x509.pem` of `android13-release`. So anyone can sign an app as the platform on this image; nothing here depends on it.

### What dropping the odex costs

`bench/scripts/android-gms-system-server.sh` booted the image twice with the stock jar and its odex and twice with the patched jar and no odex (`system-server-memory.txt`), system_server measured 100 s after boot:

| | system_server PSS | of it Code | Dalvik heap | Android's Used RAM |
|---|---|---|---|---|
| stock, run 1 | 131.8 MB | 69.7 MB | 11.6 MB | 629 MB |
| stock, run 2 | 150.1 MB | 75.0 MB | 20.4 MB | 635 MB |
| patched, run 1 | 117.4 MB | 38.8 MB | 24.5 MB | 594 MB |
| patched, run 2 | 108.1 MB | 42.9 MB | 12.9 MB | 595 MB |

Without the 47 MB odex mapped, system_server is about 25 to 40 MB smaller and Used RAM about 35 MB lower. The price is CPU: system_server's own code runs interpreted and JIT-compiled. Boot time did not change and apps started in 170 to 270 ms (`am start -W`, phase 0 had 186 ms cold), but I did not measure system_server's CPU under load. If it shows, `dex2oat64` on the device can compile the patched jar and its odex go into the overlay, as haruka does.

## The stub

`com.google.android.gms`, `/system/priv-app/TugGms`, 17 KB, version code 252432000 (microG's scheme for 25.24.32; the client library wants 12451000 or more), `forceQueryable` so that apps targeting API 30+ see it without `<queries>`. It has no persistent flag, no boot receiver, no service that starts itself, no activity and no resources. What it answers:

- Token requests. Firebase binds `com.google.android.c2dm.intent.REGISTER` and sends Messenger requests (`MessengerIpcClient`); `RegisterService` answers `what=1` with `registration_id`, acks one-way requests (Firebase sends `what=4` at start) and calls anything else unsupported. The older intent requests are answered too: the `com.google.iid.TOKEN_REQUEST` broadcast (run: `registration_id=|ID|7|tug:dev.tug.gmstest:...`, the same token as Firebase's) and `REGISTER` by `startService`. The token is `tug:<package>:<first 16 bytes of SHA-256 of package/sender>`.
- Pushes. `PushReceiver`, exported but guarded by `android.permission.DUMP`, which adb's shell holds and apps do not. It turns an FCM HTTP v1 message body (`{"data": ..., "notification": ..., "android": {"notification": ...}}`, bare or inside `{"message": ...}`, so a backend's request body pastes as it is) into the `com.google.android.c2dm.intent.RECEIVE` broadcast: `data` keys as plain extras, `notification` keys as `gcm.notification.<key>` with `gcm.n.e=1` (`channel_id` as `android_channel_id`), plus `from`, `google.message_id`, `google.sent_time` and high priority. It is sent ordered to the app's package, from the stub, which holds `com.google.android.c2dm.permission.SEND` as Firebase's receiver requires. `guest/android/gms/push.sh <adb-address> <package> '<json>'` calls it and prints `sent to <package>` or the reason nothing was sent.
- Exit. `Idle` ends the stub's process 5 s after its last call and binding ends (`System.exit`), so cached-process limits play no part.

`com.android.vending`, `/system/priv-app/TugVending`, 9 KB, no code. It is needed: `GooglePlayServicesUtilLight` returns `SERVICE_INVALID` with "requires the Google Play Store, but it is missing" without it (run, before it existed), and wants its signature equal to Play services'.

`privapp-permissions-tug-gms.xml` allowlists `FAKE_PACKAGE_SIGNATURE` and `c2dm.permission.SEND` for the stubs. Without `forceQueryable` the first run got `NameNotFoundException: com.google.android.gms` in the app; without `QUERY_ALL_PACKAGES` the stub could not name the app behind a `TOKEN_REQUEST`'s PendingIntent (`tug:null:...`). Both were fixed and rerun.

## Memory

- At rest: no process. `pidof com.google.android.gms` is empty before the test, 3 to 10 s after each call and 10 s after the last step (`check4.txt`); logcat shows `Process com.google.android.gms (pid 1573) has died: cch+5 CEM` 5 s after a request.
- During a call: 6.6 to 10.7 MB PSS (`dumpsys meminfo com.google.android.gms` right after the token request, four runs: `check1.txt` to `check4.txt`), 89 MB RSS, most of it zygote pages shared with every app.
- The token reached the app 0.2 s after the availability check, with the stub's process started for it in between.

## What I could not do, or left out

- `REGISTER` by `startService`, the client's last fallback, is refused by Android 13 when the stub is not running (`BackgroundServiceStartNotAllowedException`, run). Firebase uses it only when binding fails, which did not happen; real Play services avoids it by always running.
- After `pm clear`, the next process start (here the stub's, for a `TOKEN_REQUEST`) waited about 30 s on `StorageManagerService` and `StorageSessionController` timeouts in this image (run, `check4.txt`: "waited 33 s"). It is the image's storage service, seen for any process after `pm clear`, not the stub; not looked into further.
- `Dex checksum does not match` for `TugGms.apk` shows in logcat after each rebuild of the stub on an existing `/data`: Android keeps the first build's compiled code and runs the new apk uncompiled. Harmless for 30 lines of code; a version bump per build would avoid it.
- Pushes with the app in the background: Android refused Firebase's `startService` of the app's `FirebaseMessagingService` ("Background start not allowed") and Firebase fell back to binding it, which delivered the message. Real Play services first puts the app on the power-save allowlist for high-priority messages; the stub does not.
- Location and maps are left out (table above). An app that needs them gets `API_UNAVAILABLE` or a missing class.
- Killing the app's process for the background case needs root, which Waydroid's adb does not give (`adb root`: "not available in Waydroid"), and `am kill` left it alone (adj 102 while Firebase was bound to it); `check.sh` kills it through the waydroid container.
- Not tested: Firebase's `subscribeToTopic`, `deleteToken` (answered with `unregistered` from reading microG, not run), `rawData` messages, more than one Android user.
- From reading only: the client library's protocol (`MessengerIpcClient`, `Rpc`, the availability check), from `javap` of `play-services-cloud-messaging` 17.2.0 and `play-services-basement` 18.4.0, and microG's `PushRegisterService`.

## How to rebuild

```
TUG_HOME=~/.tug-android-gms guest/android/gms/extract-framework.sh   # once per image
guest/android/gms/build.sh                                            # jar, stubs, allowlist into guest/android/overlay
guest/android/gms/testapp/build.sh                                    # test app (Gradle 8.13 on Java 21)
TUG_HOME=~/.tug-android-gms ADB_PORT=15575 spike/android/run.sh session start
DOCKER_HOST=unix://$HOME/.tug-android-gms/docker.sock guest/android/gms/testapp/check.sh 127.0.0.1:15575
```

The patched `services.jar` (19 MB) is built, not committed (`.gitignore`). The image's `services.jar` hash: sha1 `581f0092a01bfe60a665c72dd8107447bf191389`.
