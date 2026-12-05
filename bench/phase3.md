# Tug phase 3: the daemon

- Date: 2026-12-04, about 17:30 to 20:30 UTC. Same Mac: M4 Pro, 12 cores, 24 GB, macOS 27.0.1, on mains power.
- OrbStack kept running the user's stack the whole time. During the later runs `mediaanalysisd` also used 2.5 cores (load average 7.4), which is not ours.
- Tug ran with 4 CPUs and 8 GiB. Raw output is in `results/phase3/`.

## What was built

`tugd` is one Swift process that holds the libkrun VM, its vmnet network, `~/.tug/docker.sock` (handed over by launchd), published ports, clock follow and idle stop. gvproxy, socat, the spike scripts and the Virtualization.framework daemon are gone. `tug` is the command line. `tug-agent` is a static Go program in the guest that starts containerd and dockerd, answers tugd over vsock, sets the time, changes container clocks, relays connections, and halts the VM. `tug-proxy` replaces dockerd's userland proxy so every published port also opens on the Mac.

How a connection travels: a Docker client or a client of a published port connects to tugd, which takes a kept connection to the agent (or opens one) and relays bytes in frames in both directions. The agent dials dockerd's socket or the port inside the VM. When both sides end, the agent connection goes back to the pool for the next relay.

## Acceptance tests

| Test | Result |
|---|---|
| Fresh install, cold `hello-world`, idle leaves no process | Partly. Earlier in the session, after `tug install` with an empty data disk: hello-world including the pull in 8.6 s (7.9 to 9.4 s over the runs), but the saved output is cut off (`hello_world_cold.txt`). Idle exit with no process left was shown later (`volume_persistence.txt`). Not rerun on the final build, see the subnet leak |
| Cold `docker ps` from no process (launchd starts tugd, VM boots) | 0.467 s (0.449 to 0.525), 5 runs. VM ready in 0.25 to 0.28 s of that |
| `tug stop` | 22 ms (19 to 31), 5 runs. Was 2.6 s in phase 1 |
| Idle stop | After 60 s with no client and no running container tugd exits; `pgrep` finds nothing and launchd shows `state = not running` (`volume_persistence.txt`) |
| `echo hi \| docker run -i alpine cat` | passes |
| 64 MiB through `docker run -i alpine sha256sum` | same hash as on the Mac |
| `exec -i`, `build -` (Dockerfile and tar context) | pass |
| `attach` with piped input | same as OrbStack: exits 0 at the end of input, as Docker does (`stdin_attach.txt`) |
| `ab -r -n 20000 -c 16`, nginx on 127.0.0.1:58080 | 0 failed requests in 5 of 5 runs, 10016 to 10284 req/s |
| Every published TCP and UDP port on 127.0.0.1 | TCP and UDP echo pass (`udp_forward.txt`) |
| Explicit bind address | `-p 0.0.0.0:58082:80` listens on `*:58082`, `-p [::1]:58083:80` on `[::1]:58083`, both answer 200 (`bind_address.txt`) |
| Port taken on the Mac | `docker run` fails with "Bind for 127.0.0.1:58081 failed: port is already allocated" (`port_taken.txt`) |
| Compose stack on free ports (postgres:16.4 with a named volume, redis, rabbitmq with management, bitnamilegacy/kafka, dpage/pgadmin4, rediscommander/redis-commander amd64) | every service answers from the Mac: postgres protocol, redis PING, AMQP, rabbitmq management API 200, kafka produce and consume from the Mac, pgadmin 200, redis-commander 200 (`stack_from_mac.txt`). By service name: redis-commander lists `redis:6379`, `redis-cli -h redis`, `psql -h database`, and TCP from pgadmin to database, rabbitmq, kafka and redis all work (`stack_by_name.txt`) |
| Bind mount under /Users | files show the Mac owner (501:20) in the container; root can write, and the new file is owned by 501 on the Mac; uid 1000 cannot write to a 755 folder. A Mac edit is visible in the container on the next 10 ms poll, 3 of 3 (`bind_mount.txt`) |
| Volume data survives `compose down`, idle stop, `up` | postgres row written before is there after; redis without a volume is empty, as expected (`volume_persistence.txt`) |
| Clock project `tug.clock=-30d` | both services at -30d, `tug clock --project tugbench-clock +365d` moves both to the same second, `tug status` shows "now +365d, label tug.clock=-30d", `reset` returns both to -30d. Bad input and a container without the label get clear errors (`clock_project.txt`) |
| Clock follow, simulated Mac time | a time request for Mac +2 h and then -1 d moves a plain container and a -30d container by the same amount; restoring true time brings both back (`clock_follow.txt`). The Mac clock was never changed |
| `kill -9 tugd` with the stack running | the next `docker ps` restarted the VM and answered in 0.77 s, all 6 containers came back (restart: always), a row committed before the kill was there, postgres ran crash recovery, ports answered again (`kill9.txt`) |

## Phase 1 numbers at 4 CPU / 8 GiB

| Measure | Phase 1 libkrun | Phase 3 |
|---|---|---|
| Cold boot to answer | 0.33 s to `docker version` (tugkrun by hand) | 0.467 s to `docker ps` through launchd (0.449 to 0.525) |
| Shutdown | 2.52 s | 22 ms |
| `docker run --rm alpine true` | 306 ms | 666 ms (562 to 859) with `fsync`, 803 ms (603 to 1012) with `none`. See below |
| `docker version` / `docker ps` | 18.6 / 16.8 ms | 23.5 / 16.8 ms |
| pgbench TPS, `-c 8 -j 4 -T 30` | 17550 | 16350, 15945, 15788 with `fsync`; 26921, 26938, 26653 with `none` |
| pgbench latency | 0.456 ms | 0.502 ms with `fsync`, 0.297 ms with `none` |
| Mac to container, 4 GiB through a published port | 13.7 Gbit/s to the VM IP (phase 2) | 8.03, 9.17, 9.17 Gbit/s on 127.0.0.1 |
| `ab -n 1000 -c 1` | 0.298 ms (phase 2 forwarder) | 0.365, 0.333, 0.325 ms |
| `ab -c 16` | failed after about 4355 connections (phase 2) | 10050, 10194, 10287 req/s, 0 failures |
| container to container iperf3 | not measured | 129 to 132 Gbit/s with 1 stream, 319 to 370 with 4 |
| Idle memory and CPU, 0 containers | 685 MB, 0.46% | not rerun (blocked by the subnet leak). Earlier in this phase: 712 MB, 0.4% after boot |
| Memory return after a 4 GiB load | back to 0.75 GB in 17 s | not rerun (blocked). Same libkrun free page reporting; the stack test above shows it working |

`alpine true` is slower than in phase 1 and the cause is not found. Docker events show the time is between container start and die, and only with a network: `--network none` takes 90 to 110 ms. Deleting a veth pair in the guest kernel takes 140 to 340 ms when idle and 60 to 110 ms with all 4 vCPUs busy, and back to back runs get slower (300, 618, 568, 702, 792 ms from start to die). Ruled out: disk flush mode, IPv6, network offloads, the nftables firewall backend. The Mac was under other load during these runs (above), which phase 1 was not.

## Memory and CPU with the stack idle, against OrbStack

| | OrbStack (phase 0, 10 containers, 12 CPUs, 12 GiB) | Tug (6 containers, 4 CPUs, 8 GiB) |
|---|---|---|
| Host memory, vmmap physical footprint | 2.9 GB | 2.6 to 2.7 GB |
| CPU, % of one core, 3 x 60 s | 8.29 | 7.18, 5.45, 5.22 |
| Container memory, `docker stats` | 1636 MiB | 917 MiB (kafka 389, pgadmin 255, redis-commander 127, rabbitmq 91, postgres 35, redis 11) |

The first measurement, right after the images were pulled, read 7.5 GB with 5.3 to 5.8% CPU (`stack_idle.txt`). The guest had 2.9 GB of file cache from the pulls, and Linux only shrinks its cache under pressure, which an 8 GiB guest with 1 GB in use never feels. `tug-agent` now gives back file cache that has not been used lately, once a minute, through `memory.reclaim`, and free page reporting returns it to the Mac. Measured again 2 minutes after `up`: 2.6 to 2.7 GB (`stack_idle_after_cache_return.txt`). The rest above the guest's 1.3 GB in use is free memory in pieces smaller than free page reporting returns.

The comparison is not like for like: OrbStack ran 4 more containers (mcp-grafana) and has 12 CPUs. Per container, kafka is the biggest in both (1025 MiB on OrbStack, 389 MiB here, likely heap sizing from the VM size).

## Disk flush

`diskFlush` in `~/.tug/config.json`, default `fsync`.

- `fsync` (default): libkrun's `KRUN_SYNC_RELAXED`. A flush from the guest (fsync, fdatasync, a journal commit) calls `fsync(2)` on the disk image before the guest sees it complete. That is the same guarantee a Mac program gets from `fsync`: the data has left the page cache for the drive. It is not `F_FULLFSYNC`, so the drive's own cache is not flushed, and a power cut can still lose the last writes, as for any Mac program that uses `fsync`. A crash of tugd or the guest loses nothing that was flushed.
- `none`: guest flushes are ignored. A crash of the Mac or of macOS can lose writes the guest thought were safe. A crash of tugd alone loses nothing, because writes already reached the Mac page cache.
- Cost: pgbench 15.9k TPS with `fsync` against 26.9k with `none`, 41% fewer. `alpine true` showed no difference within noise.

## The connection reset bug

Cause, in order of discovery:

1. launchd starts an agent with a limit of 256 open files, and libkrun keeps the host descriptor of every closed vsock connection for 5 s (`TIMEOUT` in its reaper). At 3000 new connections a second that is far over 256, and accepts and connects failed with EMFILE and EBADF. tugd now raises its limit to `kern.maxfilesperproc`.
2. libkrun listens for host connections to the guest with a backlog of 5, so bursts got ECONNREFUSED. tugd retries for up to 2 s.
3. Even then 1 to 3 connections per 20000 hung until ab's 30 s timeout: some vsock connections opened through libkrun under heavy churn never complete. tugd now keeps agent connections open and reuses them, so steady traffic opens almost none.

The phase 2 theory of guest TIME_WAIT collisions was wrong: OrbStack also left 16356 sockets in TIME_WAIT on the same test with no failures.

A second libkrun behaviour found on the way: when the guest closes a vsock connection first, libkrun's muxer thread spins a full core until its reaper drops the connection 5 s later. `tug status` showed 101% CPU because of it. The agent now never closes first: one-shot answers are framed and the agent waits for tugd to hang up, and port requests travel on one long lived connection.

## Network subnet leak (found at the end)

vmnet gives each new shared network a new /24 from 192.168.64.0 to 192.168.127.0 and does not take it back when the process exits without stopping its interface, which is what libkrun's `_exit` does. After 64 boots in this session, creating a shared network failed for every program on this Mac, and tugd went into a restart loop under launchd (646 runs). Fixes in the code: tugd now stops its vmnet interface and exits itself after the guest has flushed, instead of letting the guest power off; it asks for a fixed subnet, 192.168.205.0/24; and when it cannot start it closes the waiting Docker clients, so the command fails with EOF instead of launchd restarting tugd every second. None of the three could be tested: from 19:36 UTC to the end of the session (20:00), vmnet refused every shared network, from tugd and from a small probe, while host-only networks still worked. Fixing it needs root (restarting `InternetSharing`) or a reboot, and its state is kept in `/Library/Preferences/SystemConfiguration/com.apple.vmnet.plist`, so it is not known whether a reboot alone clears it. A fixed subnet may also fail after a `kill -9` if vmnet keeps that subnet reserved; that needs testing once vmnet works again.

## Code layout

Swift, 1795 lines with tests:
- `Sources/tugd` (1169): main 38, Daemon 105, Machine 66, Network 145, GuestAgent 118, AgentConnections 42, Relay 102, DockerSocket 67, PortForwards 265, PortRequests 48, ControlServer 50, IdleStop 40, ClockFollower 46, Usage 30, Log 7.
- `Sources/tug` (227): main, Daemon, Lifecycle, StatusReport, ClockChange, Installation.
- `Sources/TugCore` (201): Paths, Settings, Status, UnixSocket.
- `Tests/tugdTests` (198): relay framing and half close, port bookkeeping.

Go, `guest/agent` (1010): `clock` (time parser and tests), `vsock`, `cmd/tug-agent` (main, relay, ports, services, halt, docker, clocks, status, watch, cache), `cmd/tug-runc`, `cmd/tug-proxy`.

## Not done or not tested

- Clock follow on wake and on a real Mac clock change: the notifications are registered (`notify_register_dispatch(kNotifyClockSet)` and `IORegisterForSystemPower`), but `com.apple.system.clock_set` can only be posted by the system, and the Mac was not put to sleep. Only the time request they trigger was tested, with a simulated Mac time.
- Port forwards go through the agent over vsock, not to the VM address: macOS local network privacy blocks a launchd agent without an app bundle from connecting to the vmnet subnet (EHOSTUNREACH), while the same binary run from a shell could. Throughput is 9 Gbit/s against 13.7 in phase 2 and 26 on OrbStack.

## Completion (2026-12-05)

- Same Mac, on mains power. Raw output is in `results/phase3c/`. Times in logs are UTC.
- OrbStack ran the user's six work containers until 09:31 UTC, when the user stopped them. Numbers taken before that are marked "OrbStack busy". During the runs `top` also showed, at different times, mediaanalysisd (34%), speechmaintenanced and PerfPowerService (about 90% each), spotlight indexing and a guest kernel build on OrbStack. Each result file starts with a `top` and `uptime` line.

### 1. vmnet leak: fixed

What I found first: the shared pool is still used up. With `vmnet_network_create` the default subnet fails with 1001, as before, and a fixed subnet is accepted by `vmnet_network_create` but then fails at `vmnet_interface_start_with_network` with 1001, for every subnet tried (192.168.205, .206, 10.211.77, 172.30.205). So the untested phase 3 fix would not have booted. The older call `vmnet_start_interface` with an explicit `vmnet_start_address_key`, `vmnet_end_address_key` and `vmnet_subnet_mask_key` works: it does not take a subnet from the pool, and macOS removes its interface within 1 s when the process ends, also without `vmnet_stop_interface`. Probe: `bench/scripts/tug/vmnet-probe/main.swift`.

What changed:
- `Network.swift` starts the network that way, on 192.168.205.0/24, then 192.168.215.0/24, then 192.168.225.0/24, skipping any /24 that overlaps an address on any Mac interface (LAN, VPN, another VM tool's bridge). `"subnet"` in `~/.tug/config.json` sets one subnet and turns off the fallback.
- One `tugd` at a time: a `flock` on `~/.tug/tugd.pid`. A `tugd` started by hand while the launchd agent is installed refuses to start, so it can never take launchd's socket path.
- When the VM cannot start, `tugd` answers every Docker client with a Docker API error carrying the reason, until no client has come for 2 s, then exits. launchd starts it again only for the next command.
- `tug install` waits for launchd's socket to exist. The first `tug start` after install used to fail on that race.

| Test | Result |
|---|---|
| 30 `tug start` / container with outbound HTTP / `tug stop` cycles (`network_cycles.sh`) | 30 of 30 pass, 0 cycles with an extra interface. Start 437 to 655 ms |
| 30 idle stop cycles, `idleStopSeconds` 3 | 30 of 30, run plus idle exit 3.9 to 4.2 s, 0 extra interfaces |
| `bridge`/`vmenet` before and after both sets | identical: `bridge0 bridge100 bridge101 vmenet0 vmenet1 vmenet2` |
| `kill -9 tugd` with a container running, 10 times (`kill9_cycles.sh`) | 10 of 10: 1 s after the kill the VM's interfaces are gone; the next `docker ps` starts Tug again in 0.51 to 0.58 s, always on 192.168.205.2 |
| Second `tugd` while one runs | `another tugd is already running (pid 90847), exiting`, exit 1, Docker keeps working (`two_daemons.txt`) |
| `tugd` by hand with the agent installed | `launchd owns /Users/kratos/.tug/docker.sock; use tug start, or tug uninstall to run tugd by hand`, exit 1 |
| No usable subnet (`"subnet": "192.168.1.0"`, the LAN) | `docker ps`, `docker run` and `tug start` all print `Tug cannot start its VM: no free subnet for the VM network, these are in use: 192.168.1.0/24 (en0 has 192.168.1.12). Set "subnet" in ~/.tug/config.json to a free one, such as "10.123.45.0"`. Seven commands in a row: launchd `runs` went from 76 to 77, and stayed at 77 20 s later with `state = not running` (`network_failure.txt`) |
| Subnet of another VM tool's bridge (`192.168.97.0`, OrbStack's bridge101) | same message, naming `bridge101 has 192.168.97.0` |
| Another program holds a vmnet network on 192.168.205.0/24 | Tug skips it and boots on 192.168.215.2, outbound works, no interface left after both stop (`subnet_taken.txt`) |
| Final build recheck | 3 of 3 kills recovered in 0.52 to 0.56 s with no interface left. The 5 cycle rerun was stopped by me: outbound HTTP failed (see below), so each `wget` waited minutes (`final_build_recheck.txt`) |

What a user sees if another process uses 192.168.205.0/24: if it is an address on a Mac interface (a LAN or a VM tool's bridge), Tug uses the next subnet without saying anything. Only if all three are taken does Docker print the message above. If vmnet is asked for the exact range another program already runs, it joins that program's bridge and succeeds; in my probe test, when both then stopped, macOS left an inactive `vmenet2` behind. That is why Tug skips any subnet already on an interface. That `vmenet2` is still on this Mac (down, not in a bridge) and is from my probe, not from Tug.

The pool record in `/Library/Preferences/SystemConfiguration/com.apple.vmnet.plist` is unchanged and still needs root to clear. Tug no longer uses the pool.

### 2. Container start: cause found, 101 ms

Cause: launchd runs an agent with no `ProcessType` under macOS timer coalescing. Inside the guest a 1 ms sleep took 5.25 ms (median of 20) and a 5 ms sleep 10.3 ms. Deleting a veth pair waits on RCU grace periods and refcount sleeps measured in jiffies, which a HZ=100 kernel makes 10 ms long, and coalescing stretches each one. Plain `ip link del` of a veth took 45 to 176 ms. Phase 1 ran the VM from a shell, without coalescing, which is why it got 306 ms with the same kernel config.

Ruled out with measurements:
- Kernel config: identical to phase 1 except the 16K page test variant. `rcupdate.rcu_expedited=1` is still on the command line and `/sys/kernel/rcu_expedited` reads 1.
- dockerd 29.10.1 and Alpine 3.25 as in phase 1. daemon.json adds `tug-runc` as default runtime, `tug-proxy` and `"ip": "127.0.0.1"`.
- `tug-runc`: `--runtime runc` is within 1 to 7 ms of `tug-runc` in every setup below.
- RCU force quiescent state interval at 0 or 1 jiffy: no change (79 to 134 ms per veth either way).
- `--network none` takes 68 to 82 ms in every setup, so container create and runc are not the problem.

`docker run --rm alpine true`, 10 runs each, median (range), `start_split.py` and `start_matrix.sh`:

| Setup | back to back | 0.5 s apart |
|---|---|---|
| HZ=100, no ProcessType (phase 3 as built) | 765 ms (376 to 823) | 533 ms (401 to 643) |
| HZ=100, ProcessType Interactive | 337 ms (241 to 437) | 258 ms (227 to 277) |
| HZ=250, Interactive | 138 ms (119 to 190) | 180 ms (168 to 195) |
| HZ=1000, no ProcessType | 131 ms (117 to 168) | 181 ms (163 to 198) |
| HZ=1000, Interactive (now the default) | 93 ms (89 to 156) | 146 ms (141 to 155) |

With ProcessType Interactive the guest's 1 ms sleep takes 1.34 ms. Both changes ship: `"ProcessType": "Interactive"` in the launchd plist and `CONFIG_HZ_1000` in `tug.fragment`.

Final build with OrbStack's containers stopped (`start_final.txt`): phase 1 method (`03_latency.sh 10`) 101 ms median (94 to 128), against 306 ms in phase 1 and OrbStack's 257 ms. Split by docker events, back to back: create 41, start 28, run until die 30 (this includes the network teardown), remove 3, CLI exit 6 ms. 0.5 s apart: 167 ms total, create 85, start 42, run 28, remove 3, exit 7.

Cheapest further win I see: create plus start grows from about 69 ms to 127 ms when runs are 0.5 s apart, so most of the remaining time is the guest waking from idle, not work. Not investigated further.

Cost of HZ=1000: with the 6 service stack idle at 4 CPUs, measured back to back with the Mac quiet, the VM used 7.15 to 7.80% of a core at HZ=1000, 7.22 to 7.34% at HZ=100 and 6.95 to 7.40% at HZ=250 (3 x 60 s each). The difference is within the noise of the method.

### 3. Rerun on the final build (4 CPUs, 8 GiB)

| Measure | Phase 1 libkrun | Final build |
|---|---|---|
| Fresh `tug install` with an empty data disk, cold `docker run --rm hello-world` including pull and mkfs | not comparable | 11.9 s, 1 run (`fresh_install.txt`) |
| Cold `docker run --rm hello-world`, VM stopped, image present | n/a | 0.56 s median (0.54 to 0.69), 5 runs |
| Idle, 0 containers, 2 min after boot (OrbStack busy) | 685 MB, 0.46% | 579 to 592 MB, 0.52 to 0.60% CPU (`idle.txt`) |
| Memory after 4 GiB touched plus a 2 GiB file read | 5.5 GB back to 0.75 GB in 17 s | peak 5.6 GB, back to 730 MB in 16 s, 766 MB after 5 min; a second 4 GiB fill goes to 4.7 GB (`memory_return.txt`, `memory_samples.txt`) |
| Mac to container, 4 GiB through 127.0.0.1 | 13.7 Gbit/s (phase 2, VM address) | 6.76, 6.76, 6.78 Gbit/s (spotlight indexing at 32% at the start) |
| `ab -n 1000 -c 1` | 0.298 ms (phase 2) | 0.346, 0.279, 0.312 ms |
| `ab -n 10000 -c 16` | failed (phase 2) | 11064, 11193, 11264 req/s |
| container to container iperf3 | not measured | 133 to 138 Gbit/s with 1 stream, 337 to 379 with 4 |

### 4. Throughput: cause confirmed, vsock kept

`local_network_privacy.txt`: a 10 line C program that connects to the VM address 192.168.205.2:55555 (a listener in a host network container) connects from a shell and gets `No route to host` when the same binary runs as a launchd agent. With an embedded Info.plist carrying `CFBundleIdentifier` and `NSLocalNetworkUsageDescription`, ad hoc signed, it still gets `No route to host` and no prompt appeared. macOS grants local network access to apps it can attribute and ask about, and a bare launchd agent does not qualify. A real app bundle that the user approves once may work; that is GUI work for later. Ports stay on vsock. Today's 6.8 Gbit/s against 8 to 9 in phase 3 was measured with spotlight busy and is not a code change in the relay.

### 5. Like for like with OrbStack

Both sides ran the same six services: postgres 16.4, redis, pgadmin4, rabbitmq with management, bitnamilegacy/kafka, redis-commander. OrbStack's are the user's real containers with their real data (OrbStack has 12 CPUs and about 12 GiB); its four MCP containers were gone, so this is the same count. Tug ran the compose copy from `bench/compose/stack`, idle 2 minutes after `up --wait`, then `01_memory.sh 3` and `02_idle_cpu.sh 3 60`. OrbStack was measured at 08:28 to 08:32 UTC (`orbstack_now.txt`), Tug 12/12 at 08:57 to 09:00 (`stack_12cpu_12g.txt`), both with OrbStack's containers running.

| | OrbStack, 6 containers, 12 CPUs | Tug, 12 CPUs, 12 GiB | Tug, 4 CPUs, 8 GiB |
|---|---|---|---|
| Host memory, vmmap physical footprint | 2.7 to 2.8 GB helper + 104 MB app | 3.0 GB | 2.6 to 2.7 GB |
| Host CPU, % of one core, 3 x 60 s | 7.58, 7.98, 7.90 | 9.41, 9.19, 8.83 | 7.88, 7.28, 6.90 (OrbStack busy); 7.80, 7.22, 7.15 (quiet) |
| Container memory, docker stats | 1561 MiB (kafka 1021, pgadmin 245, postgres 150, rabbitmq 96 to 100, redis-commander 37 to 46, redis 9) | 916 MiB (kafka 394, pgadmin 247, redis-commander 129, rabbitmq 102, postgres 33, redis 11) | 894 MiB |
| Container CPU sum, docker stats, per run | 2.55, 2.16, 1.77 | 3.04, 3.27, 4.65 | 3.90, 2.59, 3.83 |
| Host CPU minus container CPU | 5.0, 5.8, 6.1 | 6.4, 5.9, 4.2 | 4.0, 4.7, 3.1 |

Per container CPU, mean of the three runs: kafka 1.35 on OrbStack against 2.40 on Tug 12/12 and 2.34 on Tug 4/8; rabbitmq 0.50 against 0.82 and 0.70; redis 0.25 against 0.38 and 0.34; pgadmin 0.05 against 0.06 and 0.06; postgres and redis-commander 0.00 on both.

Honest reading: at the same 12 CPUs Tug is behind. It uses about 0.1 to 0.2 GB more memory while its containers use 0.6 GiB less, so its VM overhead is about 2.1 GB against about 1.2 GB for OrbStack. The guest itself has 1.07 GB in use and 0.28 GB cache; the rest is freed guest memory in pieces too small for free page reporting to hand back. CPU is 1 to 1.5 points higher, and kafka alone is 1 point higher on Tug. The VM overhead part of CPU is level. At 4 CPUs and 8 GiB Tug is level on CPU and about 0.1 to 0.2 GB lower on memory. Tug is ahead on container start (101 against 257 ms), on idle with no containers (0.6 GB and the VM stops after a minute, against a resident app), and on memory return.

### 6. Code style

- Swift: every `///` doc comment removed; 33 one line comments kept, each a why the code cannot show (for example the explicit vmnet range, the launchd file limit, the vsock framing, the ProcessType). `Relay.run` became `Relay.guestStaysUsable(afterRelaying:through:)` so the Bool says what it means.
- Go: package and function doc comments removed, 10 one line whys kept; `running(label:)` became `running(withLabel)`. `guest/agent/build.sh` ran `go vet` and `go test` (clock tests pass) and rebuilt the binaries; the rootfs was rebuilt with them (same Alpine 3.25.0 and Docker 29.10.1).
- Shell: header comments removed from `build.sh` and the guest build scripts and the boot script; one why kept for the entitlements. Bench scripts keep one `Usage:` line each, which documents how to run them. The kernel patch keeps its three C comments, which are kernel style whys; editing them would mean a new kernel build and test for no functional change.
- No `tug`, `tugd`, `tugkrun` binaries or `*.dSYM` folders were in the repo root and `Sources/tugkrun` was already gone; `.gitignore` now lists them and `bench/tmp/`. Nothing else in the code refers to gvproxy, socat or tugkrun.
- `swift test`: 8 tests in 2 suites pass.

### Open: the VM sometimes loses its way out

Twice the VM could reach its gateway 192.168.205.1 and DNS, but nothing beyond it, while the Mac itself was online:
1. 08:18 to 08:25 UTC, a VM up 12 minutes after the idle and memory tests. HTTP to example.com and ping to 1.1.1.1 failed from the default bridge and from host network. `tug stop` and start fixed it.
2. About 09:52 to 10:00 UTC, during the final recheck, across several restarts on 192.168.205.0/24, about 20 minutes after OrbStack removed its second bridge when the user stopped its containers. A start on 192.168.225.0/24 worked, and the next start on 192.168.205.0/24 worked again.

In between, 20 minutes of checks every 30 s (`outbound_watch.txt`), the memory test again and 12 restarts with a 1 s pause (`restart_outbound.txt`) all kept working. 1.1.1.1 failed now and then from the guest and once from the Mac, so it is not a usable probe on this network; example.com is. The NAT for vmnet shared mode is set up by macOS (InternetSharing) and cannot be inspected without root, so the cause is not known. Next step: a probe that checks outbound right after boot and logs the bridge, plus a test without TSO and checksum offload. Until then the workaround is `tug stop`. The first network benchmark run is invalid because of the first case and because I ran `tug stop` during it; the numbers above are from the rerun.

### Still not done

- Clock follow on wake and on a real Mac clock change (unchanged from phase 3).
- Like for like CPU for OrbStack could not be rerun with the Mac quiet, because the user stopped those containers and they must not be started.
