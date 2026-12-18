# Android overlay

What Tug lays over Waydroid's LineageOS 20 images, which stay untouched on disk. Phase 1a measured each part
(`bench/android-phase1a.md`); phase 1b ships these files as they are.

- `props`: properties for Android's `[properties]` in `waydroid.cfg`.
- `remove`: paths in Android's root to hide, one per line; each becomes an overlayfs whiteout (`mknod c 0 0`) in
  the overlay's top layer.
- `overlay/`: files laid over Android's root (`overlay/system/...` over `/system`, `overlay/vendor/...` over
  `/vendor`), as Waydroid's `/var/lib/waydroid/overlay`.
- `gpu/`: laid over Android's root as well when the VM has Venus (a tugd started with `TUG_GPU=venus`); the rootfs
  build adds Mesa for Android from `build/android/mesa` (`spike/android/gpu/build-mesa.sh`) and leaves `gpu/` out
  when that is not built. Android then draws with ANGLE on Venus (`bench/android-gpu.md`). Its
  `system/etc/init/surfaceflinger.rc` is the image's with one `setenv` added, so ANGLE in SurfaceFlinger alone runs
  without `provokingVertex` and never makes KosmicKrisp's 128 MB heap, while apps keep GL's flat shading (round 5).
- `home/` and `config/`: sources of the two APKs in `overlay/`; `build.sh` builds them with the SDK's aapt2, d8 and
  apksigner and signs them with the debug key.
- `gms/`: Google Play services as a stub (`bench/android-gms.md`). `gms/build.sh` patches the image's
  `services.jar` with restricted signature spoofing (DexPatcher; `gms/extract-framework.sh` copies the jar out of
  `system.img` first) into `overlay/system/framework/`, where it is not committed, and builds the stubs of
  `com.google.android.gms` and `com.android.vending` into `overlay/system/priv-app/`, signed with their own key in
  `build/android/gms-stub.jks`. `gms/push.sh <adb-address> <package> '<json>'` delivers an FCM message.

Mac memory is `hostMemoryBytes` of the VM, idle 100 s after boot, after the guest's memory was compacted, against
the previous step. Used RAM is Android's own `dumpsys meminfo`.

| Part | What it does | Saved |
|---|---|---|
| `props`: `persist.waydroid.width=540`, `height=1200`, `ro.sf.lcd_density=420` | Android's display is a phone, 1080x2400 at 420 dpi, instead of the Mac screen (2880x1800 headless, 3024x1898 with a window) | Used RAM 1,063 to 937 MB idle. Mac idle 2,091 to 1,896 MB, but the Mac number was noisy at this step (load 5 to 7) |
| `remove`: SystemUI; `overlay/vendor/overlay/TugConfig.apk` | No status bar, navigation bar, wallpaper or keyguard. The config overlay sets `config_checkWallpaperAtBoot` false, because without SystemUI's wallpaper the window manager waited 30 s at every boot | Used RAM 937 to 706 MB; Mac 1,896 to 1,502 MB |
| `remove`: TrebuchetQuickStep; `overlay/.../TugHome/TugHome.apk`; `waydroid.blacklist_apps` | An empty home activity (`setVisible(false)`) instead of launcher3. The property keeps it from getting a Mac window | Used RAM 706 to 684 MB; Mac flat (1,502 to 1,544, inside the noise) |
| `remove`: 46 stock apps; `overlay/system/etc/init/tug.rc`; `persist.traced.enable=0` | Phone, telecom, SMS, secure element, NFC, camera, gallery, browser, clock, calendar, contacts, the input method, print, backup and wallpaper apps; init stops cameraserver, the camera provider, drm, cas, incidentd, storaged and credstore before they start, and statsd, mediadrm and mdnsd once boot completes | Used RAM 684 to 570 MB; Mac 1,544 to 1,337 MB. Persistent processes: system and networkstack only |
| `overlay/system/etc/hidden_xml/pc.xml` (empty) | No `pc` feature, so tasks are fullscreen on the phone-sized display, without Android's freeform caption | Windows, not memory |
| images in a Docker volume on the data disk, page cache dropped after boot (Tug's side, not a file here) | | Used RAM 570 to 505 MB; Mac 1,337 to 1,301 MB; guest page cache 392 to 214 MB right after the drop, 421 MB 140 s later |

## Notes

- The display size is in points: `persist.waydroid.width` and `height` are multiplied by the compositor's scale, so
  540x1200 is 1080x2400 pixels on a Retina Mac and 540x1200 at 1x.
- Without the `pc` feature every task is fullscreen on the phone-sized display. Only the task on top draws, so only
  its Mac window stays open: opening a second app closes the first one's window until it is on top again.
- Kept because Android needs them: the vibrator and light HALs (`system_server` waits for both at boot and its
  watchdog kills it after 60 s; tried), gatekeeper and keymaster (keystore), the sensors HAL, audio, media, netd, wificond.
- `mediadrm` is still running after boot: `stop` at `sys.boot_completed` did not hold, something starts it again.
