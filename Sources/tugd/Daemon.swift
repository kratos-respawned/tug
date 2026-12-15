import Foundation
import TugCore

actor Daemon {
    let agent = GuestAgent()
    let watchers = Watchers()
    let guiSessions: GuiSessions
    let appShims: AppShims
    private let settings: Settings
    private let startedAt = Date()
    private var dockerSocket: DockerSocket?
    private var controlServer: ControlServer?
    private var clockFollower: ClockFollower?
    private var network: Network?
    private var folderWatcher: MacFolderWatcher?
    private var isStopping = false

    init(settings: Settings) {
        self.settings = settings
        appShims = AppShims(agent: agent)
        guiSessions = GuiSessions(agent: agent, shims: appShims)
    }

    func run() async throws {
        let dockerSocket = try DockerSocket()
        guard !dockerSocket.startedWithoutClient else {
            log("started by launchd with no client waiting, exiting")
            exit(0)
        }
        self.dockerSocket = dockerSocket
        unlink(Paths.idleStopMark.path)
        let network: Network
        do {
            try FileManager.default.createDirectory(at: Paths.agentSocket.deletingLastPathComponent(), withIntermediateDirectories: true)
            network = try await Network.start(subnets: settings.subnet.map { [$0] } ?? Network.defaultSubnets)
            self.network = network
            try Machine.boot(settings: settings, network: network, guestFiles: Self.guestFiles)
            try await agent.waitUntilReady(timeout: .seconds(30))
            await agent.openLinks(on: network.gateway)
            try PortRequests.serve(agent: agent, forwards: PortForwards(agent: agent))
        } catch {
            await self.network?.stop()
            log("cannot start: \(error)")
            dockerSocket.refuseClients(saying: "Tug cannot start its VM: \(error)")
            exit(1)
        }
        log("VM ready at \(network.guestAddress) in \(String(format: "%.2f", -startedAt.timeIntervalSinceNow)) s")

        clockFollower = ClockFollower { [agent] in
            Task {
                do {
                    try await agent.setTime()
                    log("guest clock set to the Mac's")
                } catch {
                    log("guest clock not set: \(error)")
                }
            }
        }
        let idleStop = IdleStop(timeout: .seconds(settings.idleStopSeconds)) { [weak self] in
            log("idle, stopping")
            FileManager.default.createFile(atPath: Paths.idleStopMark.path, contents: nil)
            await self?.shutDown()
        }
        controlServer = try ControlServer(daemon: self)
        dockerSocket.startAccepting(agent: agent, idleStop: idleStop)
        let folderWatcher = MacFolderWatcher(agent: agent)
        self.folderWatcher = folderWatcher
        Machines.countRunning(agent: agent, idleStop: idleStop, homeWatcher: MacFolderWatcher(agent: agent))
        guiSessions.watch(idleStop: idleStop)
        appShims.watch()
        if settings.appSound { Sound.play() }
        Task { [agent, watchers] in
            do {
                for try await report in agent.containerReports() {
                    switch report {
                    case .running(let count):
                        idleStop.containersRunning(count)
                        watchers.send(.running(count))
                    case .boundFolders(let folders): folderWatcher.watch(folders)
                    }
                }
            } catch {
                log("lost the container reports: \(error)")
            }
        }
    }

    func status() async throws -> Status {
        async let cpuPercent = Usage.cpuPercent(over: .seconds(1))
        let guest = try JSONDecoder().decode(GuestStatus.self, from: Data(try await agent.request("status").utf8))
        var status = Status(startedAt: startedAt, cpus: settings.cpus, hostMemoryBytes: Usage.memoryFootprint(), cpuPercent: try await cpuPercent,
                      guestMemoryTotal: guest.memoryTotal, guestMemoryAvailable: guest.memoryAvailable,
                      translator: guest.translator, containers: guest.containers,
                      subnet: network.map { $0.gateway.split(separator: ".").dropLast().joined(separator: ".") + ".0" }, settings: settings)
        status.machines = try await Machines.list(agent: agent)
        status.androids = try await Android.list(agent: agent)
        return status
    }

    func shutDown() async {
        guard !isStopping else { return }
        isStopping = true
        dockerSocket?.stopAccepting()
        controlServer?.stop()
        Task {
            try? await Task.sleep(for: .seconds(60))
            log("the guest did not finish halting, exiting")
            exit(1)
        }
        do {
            try await agent.halt { [network] in await network?.stop() }
        } catch {
            log("halt failed: \(error)")
            await network?.stop()
        }
        exit(0)
    }

    private static var guestFiles: URL {
        Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent()
            .appending(path: "../share/tug").standardized
    }

    private struct GuestStatus: Decodable {
        let memoryTotal: Int64
        let memoryAvailable: Int64
        let translator: String
        let containers: [Status.Container]
    }
}
