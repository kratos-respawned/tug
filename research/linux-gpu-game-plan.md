# GPU spike, step G1: a real Linux game in the window

Goal: the owner plays SuperTuxKart, running in a Linux guest and drawn on the Mac's GPU, in the spike window, with sound and keyboard, and we have frame rates for it. The owner's aim for GPU work in Tug is Linux gaming, so this replaces the stock-desktop step as the next one.

Read first: `research/linux-gpu-spike.md` (all of it, the "Step 3 on steamac's virglrenderer" part most closely), `research/linux-gpu.md` section 4.2 (the sound patches), and `spike/gpu/` (`run-window.sh`, `prepare-vm.sh`, `guest-spike.sh`, `window/`, `steamac-patches.txt`).

Shorthand as before: `S=/Users/kratos/hehe/tug-gpu-spike`, `T=$S/tug`, `R=/Users/kratos/hehe/tug-gpu-research`.

## Decisions already made

- Host stack: steamac's virglrenderer fork (`$S/out-fork`) and the patched KosmicKrisp, as step 3 ended.
- The game runs in a container from an image built on Tug's engine and loaded from a tar. The guest still has no network.
- First game: SuperTuxKart from Fedora 44 (`supertuxkart`). It is native aarch64, free, and has both OpenGL and Vulkan renderers.
- A compositor sits between the game and the display. Try in this order and keep the first that works: `gamescope` (DRM backend; it scales the game to the output, which also solves step 3's letterbox), then `cage`, then `weston --backend=drm --shell=kiosk`.

## Milestone 1: the game on screen

1. Image `spike/gpu/fedora-game/Dockerfile`: `fedora:44` with `supertuxkart gamescope cage weston mesa-dri-drivers mesa-vulkan-drivers vulkan-tools mangohud pipewire pipewire-pulseaudio wireplumber alsa-utils evtest`. If a package name differs, find the right one with `dnf search` and note it.
2. Guest mode `game` in `guest-spike.sh`: start the compositor on the DRM device with the game as its client, `/dev/input` and `/dev/dri` passed in, logs to `share/results/game-*.log`. Start STK with `--fullscreen` at the output size and no network features (`--no-start-screen` style flags if they exist; read `supertuxkart --help` in the image).
3. STK keeps its settings in `~/.config/supertuxkart`. Mount that from `share/` so settings and the chosen renderer survive restarts.
4. The Mac side stays the spike window program. Open it on the main screen, in front.

Pass marks:
- The STK menu shows in the window, checked on your own `screencapture -l`. Save it as `research/gpu-spike/stk-menu.png`.
- The game's log or `MANGOHUD` overlay names the Venus device, not llvmpipe or lavapipe.
- Arrow keys and Return move through the menu (posted to the app's pid, as in step 3).

If the compositor shows nothing: check its log for the DRM and seat errors. `gamescope` may need `--backend drm` and a seat (`seatd` or `LIBSEAT_BACKEND=noop`). If all three compositors fail, run STK straight on KMS through SDL (`SDL_VIDEODRIVER=kmsdrm`), which needs no compositor. If that fails too, stop and report.

## Milestone 2: sound

1. libkrun: add the sound patches the plan table lists, in order: 0009, 0011, 0012, 0018, 0019, 0021, 0023, 0025. Build with feature `snd` added. 0011 touches `builder.rs` and `vstate.rs`, which Tug's own patches also touch; fix rejects by hand and save the fixed patch in `spike/gpu/`.
2. Kernel: `gpu.fragment` turns sound off (the step 2 notes mention `CONFIG_SOUND=n` from `tug.fragment`). Add `CONFIG_SOUND`, `CONFIG_SND`, `CONFIG_SND_VIRTIO` and what they need to the GPU fragment and rebuild the GPU kernel in its cached tree.
3. The window program adds the sound device (read `libkrun.h` after the patches for the call; model: steamac's launcher).
4. In the guest: `aplay -l` lists the virtio card; `speaker-test -t sine -f 440 -l 1` plays.

Pass marks: the tone is heard through the Mac's output (check with the output level meter API or by recording the default output if possible; otherwise say it is unverified by ear and leave it to the owner), no underrun lines in the guest log, and STK's menu music plays. Keep the volume low: set the guest mixer to about 20 percent before any sound.

If the sound patches cannot be made to apply or build in three tries: go on without sound, say so, and finish the other milestones.

## Milestone 3: playable

1. Keyboard: STK's default keys (arrows, Space, N, V, Escape) must arrive. Extend the key map if any are missing.
2. Pointer: the menu works with the absolute pointer from step 3. Relative mouse (pointer lock) is not needed for STK; leave it out and note it for later games.
3. Game controller: out of scope. Note it.
4. Start a single race from a script (`supertuxkart --help` lists flags such as `--track`, `--kart`, `--laps`, `--numkarts`) so a race can be started without menus for measuring.

Pass mark: a scripted one-lap race on a standard track runs to the end without a VMM abort, a device-lost line or a hang.

## Milestone 4: numbers

For one fixed scripted race (same track, 5 karts, 1 lap), record average and 1 percent low frame rate from MangoHud's log (`MANGOHUD_CONFIG=output_folder=...,autostart_log=1`) or STK's own benchmark or profile mode if it has one:

| Render size | Renderer | Graphics level |
|---|---|---|
| 1440x900 | Vulkan if STK offers it, else OpenGL on Zink | STK default |
| 1920x1200 | same | STK default |
| 2880x1800 | same | STK default |
| 1920x1200 | the other renderer | STK default |
| 1920x1200 | llvmpipe, 30 s only | lowest |

Also record: frames a second shown by the window, the copy plus upload time (step 3 saw it rise from 2 ms to 9.5 ms under an uncapped cube; see whether a vsynced game avoids that, and if it still rises find out whether it is the wait for the previous Metal command buffer), the app's CPU and memory during the race, and whether the frame rate is steady or stutters when new things first appear (shader compilation).

## At the end

- Leave the game at its main menu in the window on the main screen, in front, sound at low volume, for the owner to play. Say in the report how to start it again and how to quit.
- Write "Step G1" in `research/linux-gpu-spike.md` with every pass mark, number, failure and fix, and what the next game step needs (relative mouse, controller, Steam and FEX for x86 games).
- Separate plain commits: patch lists and kernel fragment, guest image and script, window program, notes and screenshots. Push `spike/gpu-venus`. No merge.

## Rules

- Work only under `$S`. The installed Tug is only a build engine (`docker --context tug`, `BUILD_CONTEXT=tug`); never OrbStack. Cargo is at `/opt/homebrew/opt/rustup/bin`.
- One spike VM at a time.
- Before each long build and before starting the VM run `pmset -g batt | head -1`; on battery, wait up to 10 minutes, then stop cleanly and report.
- The owner is watching. Say something shows only after you have looked at your own screenshot of it.
- No sudo, no password prompts, no brew installs, no `pmset` changes, no clock change, no screen lock. Leave `~/.tug-vmdev` and OrbStack alone. Stay out of `~/Desktop` and `~/Documents`. Do not click macOS permission dialogs; note them.
- Never mention AI, assistants or automated authorship in code, commits or files. No co-author trailers. Keep each taken patch's author line. No PRs, issues or comments on any repo.
- Stop and report when: a pass mark fails after its listed fallbacks; a build fails three times for the same reason; free disk falls under 30 GB; anything needs a change outside `$S`.
- Wait for builds in the foreground.

## Report

Under 40 lines: each milestone as pass or fail with numbers, the frame rate table, deviations and why, what is running at the end, the branch head.
