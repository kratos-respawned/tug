# GPU spike, step 3: a guest picture in a Mac window

Goal: a spinning cube, drawn by a Linux guest on the Mac's GPU, in a Mac window on the main screen, with keyboard, pointer and live resize. This is a spike. It proves the path and gives numbers. It is not product code.

Read first, in this order:
1. `research/linux-gpu-spike.md` (steps 1 and 2, what exists, the 10 deviations).
2. `research/linux-gpu.md` section 4.2 (patch table) and section 5 step 3.
3. `spike/gpu/run.sh`, `launcher.c`, `guest-spike.sh`, `build-libkrun.sh`, `steamac-patches.txt`.

Shorthand: `S=/Users/kratos/hehe/tug-gpu-spike`, `O=$S/out`, `T=$S/tug` (this worktree, branch `spike/gpu-venus`), `R=/Users/kratos/hehe/tug-gpu-research`.

## Decisions already made

- Host driver: KosmicKrisp. MoltenVK only if a milestone names it.
- The Vulkan loader from Homebrew stays, with `VK_DRIVER_FILES`, as in `run.sh`. No virglrenderer patch 0013.
- The launcher becomes a Swift AppKit program in `spike/gpu/window/`. The headless `launcher.c` stays as it is.
- Guest programs run in a container, as in step 2. The guest still has no network.

## Milestone A: the cube is on screen

1. **libkrun.** In `steamac-patches.txt` add, after 0005: `0007`, `0015`, `0016`, `0022`, and switch 0020 back to steamac's own `0020-virtio-gpu-make-the-unit-tests-build.patch` (the adapted copy existed only because 0007 was missing; delete it if the original now applies). Build with features `blk,net,gpu,input` through `build-libkrun.sh`. Run `cargo test -p devices --features gpu --lib -- virtio::gpu`.
   - If a patch does not apply: read the reject, fix the context by hand, save the fixed patch in `spike/gpu/` and note it. Do not skip a patch.
2. **Guest image.** Add `spike/gpu/fedora-kms/Dockerfile`: `fedora:44` with `kmscube weston mesa-dri-drivers mesa-vulkan-drivers vulkan-tools evtest libdrm-utils`. Build it on Tug's engine (`docker --context tug`), save it as a tar into `$S/vm/share/`, the same way `run.sh` does for `fedora-vk`.
3. **Guest script.** Add a mode `cube` to `guest-spike.sh`: load the image, then
   `docker run --rm --runtime runc --privileged --device /dev/dri -v /dev/input:/dev/input -e MESA_LOADER_DRIVER_OVERRIDE=zink tugspike/fedora-kms:44 kmscube`
   with output to `share/results/kmscube.log`. Before it, write `ls -l /dev/dri` and `modetest -c` to the results folder.
4. **The window program** (`spike/gpu/window/`, one Swift package, AppKit, no storyboard):
   - Same VM setup as `launcher.c` (kernel, two disks, share, console log, `krun_set_gpu_options2` with Venus and no virgl, 8 GiB window).
   - `krun_add_display(ctx, 2880, 1800)` and a display back end set with `krun_set_display_backend`. The struct is in `$S/libkrun/include/libkrun_display.h` (not copied to `$O/include`; add it to the header search path). Model: `$R/steamac/host/launcher/Sources/steamac-vm/DisplayBackend.swift` and `Renderer.swift`. Read them for the design and write Tug's own, shorter.
   - The back end gives frames in CPU memory. Copy each into an `MTLTexture` and draw it to a `CAMetalLayer` in an `NSWindow` of 1440x900 points with `contentsScale` 2.
   - `krun_start_enter` never returns, so call it on its own thread and keep AppKit on the main thread.
   - Wrap it in a small `.app` bundle, signed ad hoc with the hypervisor entitlement (`tugd.entitlements`), bundle id `dev.tug.gpu-spike`.
   - Log once a second to stderr: frames shown, and the average time for the copy plus upload of a full frame.
5. Add `spike/gpu/run-window.sh` that prepares the VM folder as `run.sh` does, writes mode `cube`, and opens the app.

Pass marks for A:
- The cube shows in the window. Save a screenshot with `screencapture -l <window id>` to `research/gpu-spike/cube.png`.
- `kmscube.log` reports at least 60 frames a second.
- `glxinfo`-free check of the driver: the log from `kmscube` or `eglinfo -B` in the same container names `zink` and `Venus`.
- Copy plus upload of a full 2880x1800 frame is under 4 ms on average.

If the window stays black:
1. Check `share/results` for the `modetest` output and the kernel log for `virtio_gpu`. No connector means the display back end or `krun_add_display` is wrong.
2. If the connector is there and `kmscube` runs but nothing arrives: run `kmscube` without the Zink override (software). If that shows, Zink cannot scan out on unpatched KosmicKrisp. Then apply steamac's KosmicKrisp patches 0016 to 0021 (`$R/steamac/host/kosmickrisp/patches/`) and virglrenderer 0001, rebuild, retry.
3. Still black: try MoltenVK once (`moltenvk` argument, as in `run.sh`).
4. Still black on both: **stop and report**. Do not invent another route.

## Milestone B: keyboard and pointer

1. Add one virtio keyboard and one absolute pointer with `krun_add_input_device`. The structs are in `$S/libkrun/include/libkrun_input.h`. Model: `$R/steamac/host/launcher/Sources/steamac-vm/InputDevice.swift`, `LinuxInput.swift`, `Keymap.swift`, `PointerMap.swift`.
2. The view takes `keyDown`, `keyUp`, `flagsChanged`, mouse moves, the three buttons and scroll, and writes Linux input events. A US key map for letters, digits, Return, Escape, arrows and modifiers is enough.
3. Add guest mode `input`: `evtest` on each `/dev/input/event*` for 20 s, to `share/results/evtest-*.log`.

Pass marks for B: with the window key, typing `tug` and clicking once shows `KEY_T`, `KEY_U`, `KEY_G` and `BTN_LEFT` in the logs, and `ABS_X`/`ABS_Y` values move across their full range when the pointer crosses the window. Inject the events with `CGEvent` posted to the app's own pid so the owner's keyboard is not used; if that is refused, note it and leave this for the owner to try by hand.

## Milestone C: live resize

1. On window resize (end of live resize, and at most 4 times a second during it) call `krun_display_resize` from patch 0007 with the new size in pixels.
2. Add guest mode `weston`: `weston --backend=drm` in the same container with `weston-simple-egl`, so there is a compositor that follows mode changes. `kmscube` does not.

Pass marks for C: after dragging the window from 1440x900 to 1200x800 points, `modetest -c` (run in a loop to the results folder) shows a 2400x1600 mode within 1 s, and the picture fills the window without stretching. Save a screenshot before and after.

## Milestone D: numbers and notes

Record in `research/linux-gpu-spike.md` under a new "Step 3" heading:
- Each pass mark with its number, and each failure with what fixed it.
- `kmscube` frames a second at 2880x1800 on Zink, and on software (no override) for comparison.
- CPU of the window program while the cube spins, and while the guest is idle (`top -l 5 -pid`).
- Memory of the window program after 10 minutes.
- What the pointer cursor does (the plan expects none: steamac drops the cursor image).
- What blocks step 4 (a stock Fedora desktop), if anything.

## At the end

- Leave the window open on the main screen with the cube spinning, for the owner to look at, and say in the report how to start it again (`spike/gpu/run-window.sh`) and how to stop it (quit the app).
- Commit in separate plain commits: the patch list, the guest image and script, the window program, the notes and screenshots. Push `spike/gpu-venus`. No merge.

## Rules

- Work only under `$S`. Never write into `/Users/kratos/hehe/tug-integration/build/` or `vendor/libkrun/` of another checkout. The installed Tug is used only as a build engine: `docker --context tug`, `BUILD_CONTEXT=tug`. Never OrbStack. Cargo is at `/opt/homebrew/opt/rustup/bin`.
- Only one spike VM at a time. Stop it before starting another mode. It needs about 4 GiB.
- No sudo, no password prompts, no brew installs, no `pmset`, no clock change, no screen lock. Leave `~/.tug-vmdev` and OrbStack alone. Stay out of `~/Desktop` and `~/Documents`.
- If macOS shows a permission dialog, do not click it. Note it and continue with what does not need it.
- Never mention AI, assistants or automated authorship in code, commits or files. No co-author trailers. Keep each taken patch's author line.
- No PRs, issues or comments on any repo.
- Stop and report, rather than improvise, when: a pass mark fails after its listed fallbacks; a build fails three times for the same reason; free disk falls under 30 GB; anything would need a change outside `$S`.
- Wait for builds in the foreground.

## Report

Under 40 lines: each milestone as pass or fail with its numbers, every deviation from this plan and why, what is running at the end, the branch head.
