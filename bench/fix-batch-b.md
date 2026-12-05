# Fix batch B (2026-12-06)

Branch `fix/trial-stability`. M4 Pro, macOS 27.0.1, Tug VM at 4 CPUs and 8 GiB. Raw output is in `bench/tmp/fixb/` (not committed). Scripts are in `bench/scripts/tug/`.

## 1. Leftovers from batch A

### fresh.sh

`zsh bench/scripts/tug/fresh.sh` on batch A's final build: 67 of 67 pass, 0 failures (`bench/tmp/fixb/fresh-before.txt`).

### Swift warning at Daemon.swift:93

A clean build with Swift 6.4.2 in Swift 6 language mode (strict concurrency is complete in that mode) gives no warning, also with `-Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors` and with the upcoming features `NonisolatedNonsendingByDefault` and `InferIsolatedConformances`:

```
swift build --build-path <scratch> -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
swift build --build-path <scratch> -Xswiftc -enable-upcoming-feature -Xswiftc NonisolatedNonsendingByDefault
```

The closure at line 93 is passed to `GuestAgent.halt(beforePowerOff: @Sendable () async -> Void)` and captures only `network`, a `Sendable` class, so it is safe as written. The message names the type `() async -> Void` without `@Sendable`, which is the parameter type before batch A marked it `@Sendable`; SourceKit was showing a diagnostic from that earlier state of the file. Nothing to change.

### Cold `docker ps`

`zsh bench/scripts/tug/cold_start_split.sh 3` stops the VM, times a cold `docker ps`, and splits the time with the tugd log and dockerd's own log in the guest. Seconds from the command:

| Engine | `docker ps` | VM ready | dockerd starts | restoring containers | buildkit start | API answers |
|---|---|---|---|---|---|---|
| This engine (user's stack, 39 images, 256 build cache records) | 1.503, 1.344, 1.234 | 0.27 to 0.40 | 0.87, 0.46, 0.52 | 0.155, 0.147, 0.150 | 0.393, 0.654, 0.471 | 1.460, 1.304, 1.188 |
| Empty engine on a scratch data image | 0.503, 0.611, 0.543 | 0.27, 0.27, 0.29 | 0.42, 0.41, 0.43 | 0.014, 0.013, 0.012 | 0.050, 0.166, 0.074 | 0.497, 0.606, 0.536 |

The empty engine runs the same build as the full one, with every batch A change (port proxies, the agent start script, sysctls, the `tug` cgroup, trim, `page_reporting_order`), and answers in 0.50 to 0.61 s, as phase 3's 0.47 s. Where the full engine's extra 0.7 to 0.9 s goes:

- **dockerd's BuildKit start, 0.39 to 0.65 s against 0.05 to 0.17 s.** dockerd loads every build cache record and checks it against the snapshotter before it serves the API (`Initializing buildkit` to `Completed buildkit initialization` in `/var/log/dockerd.log`). The trial testers' builds left 256 records and 4.5 GB of build cache. This is stock dockerd and grows with the build cache; `docker builder prune` brings it back. Not Tug's.
- **Restoring the `restart: always` stack, 0.15 s.** dockerd starts the 6 containers in parallel inside its restore step, before it serves the API. Stock behaviour; 0.15 s did not justify patching dockerd.
- **dockerd starting later, 0.05 to 0.45 s.** Varies run to run with the size of the data disk's state (containerd metadata, ext4 journal).

Nothing batch A added shows up. No change made.

How the empty engine was measured: a temporary environment override `TUG_DATA_IMAGE` in `Paths.swift`, set with `launchctl setenv` for the launchd agent, pointed tugd at `bench/tmp/fixb/scratch-data.img`. The override, the environment variable and the scratch image were removed afterwards and tugd was rebuilt from the committed source.
