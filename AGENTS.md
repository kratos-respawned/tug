# Driving Tug from scripts and tools

Tug is a Docker engine for macOS. Talk to Docker as usual; use `tug` only for the VM itself, health and clocks.

## Where things are

- Docker context: `tug`. Use `docker --context tug ...` or `DOCKER_CONTEXT=tug`. Tug never changes the current context.
- Docker socket: `unix://$HOME/.tug/docker.sock`. Set `DOCKER_HOST` to it for tools that ignore contexts.
- There is no `/var/run/docker.sock` on the Mac for Tug.
- Logs: `~/.tug/tugd.log` (daemon), `~/.tug/console.log` (VM console).
- Settings: `~/.tug/config.json`. Images, containers and volumes: `~/.tug/data.img`.
- Any Docker command starts the VM; it stops after 60 s with no container and no client.

## Check that Tug is healthy

```
tug doctor --json
```

Exits 0 when no check fails, 1 when one does. It starts the VM if it is stopped, to ping Docker. One line of JSON:

```
{"checks":[{"detail":"...","fix":"...","name":"engine","result":"fail"}, ...],"passed":false}
```

- `result` is `pass`, `fail` or `skip`. `fix` is present on `fail` and says what to run or change.
- Checks, in order: `system` (macOS 26+, Apple silicon, hypervisor), `entitlements` (on `tugd`), `launchd agent` (loaded, binary exists), `files` (kernel, root disk, readable `config.json`), `disk space` (5 GB free or more), `docker CLI` (on `PATH`), `docker context` (`tug` points at the socket), `engine` (answers `/_ping`, with the time and whether it was a cold start), `ports` (published ports of stopped containers are free on the Mac).
- Without `--json` it prints one line per check: `pass|fail|skip  <name>  <detail>[; <fix>]`.

## Commands

| Command | Prints | Starts the VM |
|---|---|---|
| `tug status --json` | one JSON object, below | no |
| `tug status` | the same facts as text | no |
| `tug doctor [--json]` | checks, above | yes, if stopped |
| `tug start` | `Docker is ready (<time>)` | yes |
| `tug stop` | `stopped`, or `Tug is not running` | no |
| `tug clock <container> <time\|reset>` | `<name>  <time> UTC  (<offset>)` per container | no |
| `tug clock --project <project> <time\|reset>` | the same, for every running container of a compose project | no |
| `tug machine list [--json]` | one row per machine, or a JSON array of the objects below | no |
| `tug machine info <name> [--json]` | one machine as text or one JSON object | no |
| `tug machine create <name> [--image ubuntu:24.04] [--arch arm64\|amd64] [--clock <time>]` | progress, then how to open it; leaves it running | yes, if stopped |
| `tug machine start\|stop\|delete <name>` | nothing | yes, if stopped |
| `tug machine shell <name> [-- <command>...]` | the command's output; exits with its status | yes, if stopped |
| `tug clock --machine <name> <time\|reset>` | the same as for containers | no |
| `tug vm list\|info [<name>] [--json]` | desktop VMs, below | no |
| `tug vm set <name> [--cpus N] [--memory 8G] [--display sharp\|smooth] [--discard-state]` | the settings it now has | no |
| `tug app run [--machine <name> \| --container <name> \| --image <image>] [--clock <time>] [--x11-scale mac\|native] -- <command>...` | the session id once a window shows, or after 10 s; its windows open as Mac windows | yes, if stopped |
| `tug app list [--json]` | one row per Mac launcher of a machine's app, or a JSON array of `{"id","machine","name","path"}` | no |
| `tug app windows [--json]` | one row per window, or a JSON array of sessions | yes, if stopped |
| `tug app stop <session>` | nothing | yes, if stopped |
| `tug android delete <instance>` | `deleted <instance>`, with the titles of the app windows it closed; stops it first and removes its /data, adb port and launchers; refuses `android` while one of its windows is open | yes, if stopped |
| `tug android open [<instance>] <url>` | `opened <url>`, or exits 1 with `tug: no app in Android <instance> opens <url>`; starts or thaws the instance (default `android`) | yes, if stopped |
| `tug install` / `tug uninstall` | what was added or removed | no |
| `tug help` | usage | no |

- The VM stops after `idleStopSeconds` with no running container or machine and no Docker client, and boots on the next Docker command. A container Docker restarted by its restart policy counts as running once it has stayed up 10 s, so one that crashes in a loop does not keep the VM up.
- When it boots, a container stopped by hand stays stopped, whatever its restart policy, until it is started again. One that was running when the VM went down starts again as its restart policy says. Restart policies are never changed.

## Desktop VMs

Full Linux VMs in their own `Tug VM` process, apart from Docker; tugd does not need to run. Each lives in `~/.tug/vms/<name>/`.

| Command | Prints |
|---|---|
| `tug vm create <name> --iso <path or URL> [--sha256 <hash>] [--cpus 4] [--memory 4G] [--disk 64G]` | `created <name>, ...` |
| `tug vm list [--json]` | a table, or a JSON array of the object below |
| `tug vm info <name> [--json]` | the facts as text, or the object below |
| `tug vm open <name>` | `<name> started in <time>` or `resumed in <time>`, and shows the window |
| `tug vm start <name> --headless` | the same, without a window |
| `tug vm suspend <name>` | `suspended <name> in <time>` |
| `tug vm stop <name> [--force]` | `stopped <name>` |
| `tug vm delete <name>` | `deleted <name>`; fails while it runs |

`--json` prints pretty-printed JSON, keys sorted, sizes in bytes:

```
{"cpus":4,"diskBytes":68719476736,"diskUsedBytes":8572026880,"display":"2560x1476","folder":"/Users/me/.tug/vms/dev",
 "guestTools":"1","memoryMiB":4096,"name":"dev","notShutDown":false,"state":"running"}
```

- `state` is `running`, `suspended` (memory saved to disk) or `stopped`.
- `notShutDown` is true when the `Tug VM` process was killed; the next start is a cold boot.
- `display` (guest pixels) and `guestTools` (version of the connected guest tools) are present only while running. `installer` is present until the guest has installed to its disk.
- Exit codes as below: 1 with one `tug: ` line for a missing or busy VM, 2 for wrong usage, including a bad `--cpus`, `--memory`, `--disk` or name.

## Exit codes

- `0` done. `tug status` exits 0 when the VM is stopped, and `tug stop` when it is not running.
- `1` failed: the reason is one line on stderr, starting `tug: `.
- `2` wrong usage: unknown command or arguments.
- `3` Tug is not installed, or not running when the command needs it (`tug start`, `tug clock`).

## `tug status --json`

Never starts the VM. Stopped:

```
{"version":1,"vm":"stopped"}
```

Running (keys sorted, dates ISO 8601 UTC, sizes in bytes):

```
{"status":{"containers":[{"image":"busybox","label":"-30d","name":"clocked","offsetSeconds":-2592000}],
 "cpuPercent":1.01,"cpus":2,"guestMemoryAvailable":1889570816,"guestMemoryTotal":2076139520,"hostMemoryBytes":449562088,
 "settings":{"cpus":2,"diskFlush":"fsync","idleStopSeconds":900,"memoryMiB":2048,"portsOnAllAddresses":false,"x86":"fex"},
 "startedAt":"2026-12-07T14:55:46Z","subnet":"192.168.205.0","translator":"FEX-2612"},"version":1,"vm":"running"}
```

- `containers` lists running containers only. `offsetSeconds` is the container clock minus the Mac clock. `label` is its `tug.clock` label, absent if none. `translator` is present only on a container whose x86 translator differs from the default (top-level `translator`).
- `hostMemoryBytes` is what the Mac charges the VM; `cpuPercent` is of one core, over the last second.
- `version` is the version of tugd's control format, whose status reply this is.

## Container clocks

- Move a running container: `tug clock <container> -30d`. Values: `-30d`, `+2h`, `+90m`, `+45s`, `2026-01-01T09:00:00` (UTC), `2026-01-01T09:00:00+05:30`.
- Move a compose project at once: `tug clock --project <project> +60d`. Back to its label or the Mac clock: `reset`.
- Start on a moved clock: label `tug.clock=-30d` (`docker run --label tug.clock=-30d ...`, compose `labels: { tug.clock: "-30d" }`).
- `tug.clock=none` keeps the VM's clock; such a container cannot be moved.
- Read one container's clock: `docker --context tug exec <container> date -u`, or its entry in `tug status --json`.
- Only the wall clock moves; monotonic time and uptime do not. `docker restart` returns to the label clock.

## x86 images

- `--platform linux/amd64` runs under FEX by default. Label `tug.x86=qemu` runs one container under QEMU instead.
- `"x86": "qemu"` in `~/.tug/config.json` makes QEMU the default.

## Shared folders

- The VM sees only `/Users` from the Mac. Mac folders to bind mount must be under `/Users`.
- Places only a Mac has: `/tmp`, `/private`, `/var/folders`, `/Volumes`, `/Applications`, `/Library`, `/System`, `/cores`, `/opt/homebrew`, `/usr/local`. A container create that binds a source in one of them which exists on the Mac fails with Docker's error `bind source path <path> is on the Mac outside /Users ...`; `docker run` exits 125.
- Every other source outside `/Users` is the VM's own path, as before: `/`, `/etc/ssl/certs`, `/etc/hosts`, `/usr/share/zoneinfo`, `/var/lib/docker/...`, `/proc`, `/var/run/docker.sock`. Named volumes and tmpfs are unaffected.
- The check uses the source as written, and a source in a Mac-only place that the Mac does not have passes to the VM.
- The VM's `/run/tug` (also `/var/run/tug`) holds Tug's own sockets and every app session's. No container may bind anything in it, by any path, symlink, `/proc/<pid>/root` or local volume (`--opt device=`): `docker run` exits 125 with `bind source ... is in the VM's /run/tug ...`, also for a client on a Docker socket mounted into a container. A recursive bind of a folder above it, such as `-v /:/host`, gets an empty read-only folder in its place.

## App windows

- Each session's Wayland and X11 sockets are mounted only into its own machine or container (label `tug.gui=true`, or `tug app run`). Its compositor also refuses a Wayland program from any other cgroup.
- `tug app run` waits up to 10 s for the first window. A session that ends before one shows exits 1 with `tug: <app> ended before it showed a window (exit status N)`, followed, for a machine, by the last 10 lines the program wrote. A launcher in `Tug Apps` shows the same text in its `<Name> did not start` alert.
- X11 programs draw at 1x and the Mac scales them up smoothly, so every X11 toolkit comes out at the size a 1x Linux desktop gives it and a 1024x768 X11 window is 1024x768 points: Xwayland's screen is the Mac's in points, `Xft.dpi` is 96, `XCURSOR_SIZE` is 24 and there is no `GDK_SCALE`. Wayland programs still draw sharp at the Mac's 2x. `--x11-scale native` (machines only) lets a session's X11 programs draw at 2x themselves, for those that scale well on their own (Qt 5, Electron and JetBrains IDEs on X11): `Xft.dpi` 192, `GDK_SCALE=2`, `XCURSOR_SIZE=48`. A launcher does the same with the key `TugX11Scale` set to `native` in its `Info.plist` (`plutil -replace TugX11Scale -string native <launcher>/Contents/Info.plist`, then `codesign --force --sign - <launcher>`); tugd keeps the key when it writes the launcher again.
- Programs in a machine get `XDG_RUNTIME_DIR=/run/user/<uid>`, which the agent makes; without it GTK programs fall back to X11.
- Not covered: a `--privileged` container is root in the VM and reaches every session. A container with `--pid host`, or a bind of `/proc`, reaches a session's X11 socket through `/proc/<pid>/root` of one of its programs whenever it holds that program's capabilities, as a default root container does for GUI containers and machines; the session's Wayland socket refuses it.
- Sound is one PulseAudio for every session. A session sees only its socket, not the pipe to the Mac, but any session can list, record (`parec -d mac.monitor`), mute or move what another plays.

## Machines

A machine is a Linux distro with systemd (OpenRC on Alpine) that keeps what you install, in Tug's VM. It is not a container: `docker ps` and `docker system prune` do not see it.

- Images: `ubuntu`, `debian`, `fedora`, `alpine`, and `archlinux` with `--arch amd64` only. Creating takes 15 to 50 s.
- It shares the VM's network: a server listening in it on a wildcard or loopback address is on `localhost` on the Mac within about 1 s. Containers' published ports are on its `localhost`; the Mac is `host.docker.internal`.
- `/Users` is the Mac's, at the same path. The machine's user is the Mac user's name with uid 1000 and passwordless `sudo`; files it creates are owned by the Mac user.
- `tug machine shell <name> -- <command>` runs as that user in the current directory when it is under `/Users`, and starts the machine if it is stopped. A machine left running starts again with the VM, and keeps the VM from stopping when idle.
- JSON fields: `name`, `image`, `arch`, `user`, `state` (`running` or `stopped`), `offsetSeconds`, and `clock` (its `--clock`) and `memoryBytes` (while running) when present. `tug status --json` lists them under `status.machines`.
- `list` and `info` do not start the VM. While it is stopped they show the machines tugd last saw, from `~/.tug/machines.json`, all `stopped`; tugd rewrites that file whenever a machine is created, deleted, started, stopped or has its clock moved.

## Desktop VMs

A desktop VM is a whole Linux system in its own `Tug VM` process, apart from the Docker VM; `tug vm` commands never start tugd. Each lives in `~/.tug/vms/<name>/`.

- `tug vm set` changes a VM that is not running. CPUs go from 1 to the Mac's cores, memory from 2G to three quarters of the Mac's.
- New CPUs or memory on a suspended VM discard its saved state, so it boots fresh: without `--discard-state` that exits 1 and changes nothing. The display alone keeps the saved state.
- On a running VM it exits 1 and says why. The display of a running VM is switched in its window's View menu.
- The disk cannot grow yet: the guest's partition would need resizing by hand.

## Linux apps on the Mac

- Every app a machine's `.desktop` files show (`/usr/share/applications`, `~/.local/share/applications`, flatpak and snap exports; not hidden, not `Terminal=true`, not `OnlyShowIn`) gets a launcher, `~/Applications/Tug Apps/<Name>.app`, within a second or so of installing it. Spotlight and the Dock find it; starting it wakes Tug and the machine, and the app's windows sit under its Dock icon. A tugd run with `TUG_HOME` writes them to `$TUG_HOME/Applications/Tug Apps` instead.
- The same app in a second machine is `<Name> (<machine>).app`. A launcher keeps its name while its app keeps its own. Removing the package or deleting the machine removes the launcher; `tug uninstall` removes the folder.
- A GUI program started from `tug machine shell` opens under its app's launcher when one matches its app id.
- Sound: GUI containers, machines and their shells have `PULSE_SERVER` set to a PulseAudio in the VM, which plays on the Mac's default output. Output only. `"appSound": false` in `config.json` turns it off. The Mac's audio engine stops 5 s after the last sound.

## Known limits

- Published ports open on 127.0.0.1 and ::1 only, unless the port names an address or `"portsOnAllAddresses": true`.
- `host.docker.internal` does not reach Mac servers bound to 127.0.0.1 only. No IPv6 to the internet.
- The first Docker command after the VM stopped takes about 1 s while it boots.
- x86 under FEX is 7 to 15% slower than Rosetta, and an x86 JVM uses about 1 GiB more memory; give it 2 GiB or more.
- First reads on bind mounts got faster, but `find` and a repeated `tar` are still behind OrbStack. Over a 44,439-file `node_modules`, measured on a busy Mac (load 19 to 27): first `tar` 3.47 to 1.80 s (OrbStack 1.79), first `find` 0.72 to 0.47 s (OrbStack 0.28 to 0.35), second `tar` 1.92 to 1.81 s (OrbStack 1.36); OrbStack's numbers are from another, quieter day (`bench/perf-reads-relays.md`). Bind mounts cache names for 0.5 s and attributes for 0.1 s.
- Memory goes back to the Mac within about 90 s after load, not at once (`bench/fix-batch-c.md`).
- `diskFlush` is `none`, `fsync`, `barrier` or `full`, and `fsync` is the default: a VM crash loses nothing, a power loss can lose the last commits. `barrier` keeps the order of writes and `full` keeps every flushed write after a power loss, both at a cost in database speed (`bench/fix-batch-c.md`).
- Killing `tugd` stops the VM as a power cut would.
- Only one `tugd` runs at a time.
- Arch machines run under FEX, where systemd's journald and D-Bus fail: the shell works, `systemctl` does not.
- A machine's server on a port below 1024 is not on the Mac's localhost: macOS refuses that bind to tugd, as it does for published ports.
