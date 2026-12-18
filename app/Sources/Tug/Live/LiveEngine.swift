import Foundation
import Observation
import TugCore

// The real engine: tugd's control socket for Tug's own state, the Docker Engine API for everything Docker knows.
// While the VM is down the app holds no connection and polls nothing; it waits for tugd's sockets to appear.
@Observable
final class LiveEngine: Engine {
    let isDemo = false
    let canSwitchTranslator = false
    let canListFiles = false

    private(set) var state = EngineState.stopped
    private(set) var machine = MachineUsage(cpu: 0, cpuCount: 0, memory: 0, memoryLimit: 0)
    private(set) var failure: EngineFailure?
    private(set) var machines: [Machine] = []
    private(set) var androids: [AndroidInstance] = []
    private(set) var androidApps: [AndroidApp] = []
    let vmLimits = VMLimits.mac
    private var status: Status?
    private var savedSettings: Settings

    var containers: Loadable<[Container]> { mirror.containers }
    var images: Loadable<[ContainerImage]> { mirror.images }
    var volumes: Loadable<[Volume]> { mirror.volumes }
    var networks: Loadable<[Network]> { mirror.networks }
    var usage: [Container.ID: Usage] { meter.usage }
    var virtualMachines: [VirtualMachine] { vms.machines }

    var settings: EngineSettings {
        get { EngineSettings(savedSettings) }
        set {
            savedSettings = newValue.applied(to: savedSettings)
            later.once("save settings", after: .milliseconds(400)) { [weak self] in self?.saveSettings() }
        }
    }

    var settingsWaitForRestart: Bool {
        guard let running = status?.settings else { return false }
        return running != savedSettings
    }

    @ObservationIgnored private let mirror = DockerMirror()
    @ObservationIgnored private let meter = UsageMeter()
    @ObservationIgnored private let later = Later()
    @ObservationIgnored private var greeting: Task<Void, Never>?
    @ObservationIgnored private var session: Task<Void, Never>?
    @ObservationIgnored private var machineWatch: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var retryWait = Duration.milliseconds(500)
    @ObservationIgnored private var home: HomeWatcher?
    @ObservationIgnored private var windows: WindowsOnScreen?
    @ObservationIgnored private var isOnScreen = false
    @ObservationIgnored private var isTooOld = false
    @ObservationIgnored private lazy var vms = VMShelf { [weak self] in self?.fail($0) }
    @ObservationIgnored private var listedMachines: [MachineInfo] = []
    @ObservationIgnored private var machineWork: [Machine.ID: MachineStatus] = [:]
    @ObservationIgnored private var newMachines: [Machine.ID: Machine] = [:]
    @ObservationIgnored private var listedAndroids: [AndroidInfo] = []
    @ObservationIgnored private var androidWork: [AndroidInstance.ID: AndroidStatus] = [:]
    @ObservationIgnored private var appsReadAt: Date?

    init() {
        savedSettings = (try? Settings.load()) ?? Settings()
        machine = Self.resting(savedSettings)
        // Until tugd's first answer, which takes a second, rather than a stopped engine that is not stopped.
        if Self.controlSocketExists { state = .connecting }
        mirror.containersChanged = { [weak self] in self?.meter.setRunning($0) }
        mirror.containerStarted = { [weak self] _ in
            self?.later.once("status", after: .seconds(1)) { await self?.refreshStatus() }
        }
        home = HomeWatcher { [weak self] in self?.homeChanged() }
        windows = WindowsOnScreen { [weak self] visible in self?.windowsChanged(visible) }
        connect()
        vms.reload()
        Task { await refreshMachines() }
        refreshAndroidApps()
    }

    // tugd's sockets, the saved machine list and the VMs folder all live in the home.
    private func homeChanged() {
        connect()
        vms.reload()
        later.once("machines", after: .milliseconds(100)) { [weak self] in await self?.refreshMachines() }
    }

    // MARK: Engine state

    private func connect() {
        guard session == nil else {
            if !Self.controlSocketExists && state == .running { state = .stopping }
            return
        }
        guard greeting == nil else { return }
        guard Self.controlSocketExists else { return settle() }
        // Running is shown only once tugd has answered, so a tugd that refuses the app never flashes the lists.
        greeting = Task {
            defer { greeting = nil }
            do {
                follow(try await ControlClient().status())
            } catch ControlError.refused {
                isTooOld = true
                giveUp()
            } catch {
                giveUp()
            }
        }
    }

    private func giveUp() {
        if state == .starting || state == .connecting { state = .stopped }
        settle()
    }

    private func follow(_ first: Status) {
        retry?.cancel()
        retry = nil
        retryWait = .milliseconds(500)
        isTooOld = false
        state = .running
        mirror.start()
        session = Task {
            do {
                for try await event in ControlClient().events() {
                    if event == .clocksChanged { later.once("status", after: .milliseconds(200)) { await self.refreshStatus() } }
                }
            } catch ControlError.refused {
                isTooOld = true
            } catch {}
            session = nil
            wentDown()
        }
        show(first)
        watchMachine()
        Task { await refreshMachines() }
    }

    private func wentDown() {
        machineWatch?.cancel()
        machineWatch = nil
        later.cancelAll()
        mirror.stop()
        meter.stopAll()
        status = nil
        listedAndroids = []
        showAndroids()
        machine = Self.resting(savedSettings)
        settle()
        Task { await refreshMachines() }
    }

    // Down: say why, and if a stale socket is left behind, try again a little later.
    private func settle() {
        if state != .starting {
            state = if isTooOld && Self.controlSocketExists { .tooOld }
                else if !Self.isInstalled { .notInstalled }
                else if FileManager.default.fileExists(atPath: Paths.idleStopMark.path) { .idle }
                else { .stopped }
        }
        guard Self.controlSocketExists, retry == nil else { return }
        let wait = retryWait
        retryWait = min(retryWait * 2, .seconds(30))
        retry = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            retry = nil
            connect()
        }
    }

    private func windowsChanged(_ visible: Bool) {
        isOnScreen = visible
        meter.setVisible(visible)
        watchMachine()
    }

    // tugd measures its CPU over a second per status, so this runs only while a window shows it.
    private func watchMachine() {
        guard isOnScreen, session != nil else {
            machineWatch?.cancel()
            machineWatch = nil
            return
        }
        guard machineWatch == nil else { return }
        machineWatch = Task {
            while !Task.isCancelled {
                await refreshStatus()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func refreshStatus() async {
        guard let status = try? await ControlClient().status(), session != nil else { return }
        show(status)
    }

    private func show(_ status: Status) {
        self.status = status
        mirror.facts = TugFacts(status)
        let limit = Int64(status.settings?.memoryMiB ?? 0) << 20
        machine = MachineUsage(cpu: status.cpuPercent / Double(max(status.cpus, 1)), cpuCount: status.cpus,
                               memory: Int64(status.hostMemoryBytes), memoryLimit: limit > 0 ? limit : status.guestMemoryTotal)
        if let machines = status.machines {
            listedMachines = machines
            showMachines()
        }
        if let androids = status.androids {
            listedAndroids = androids
            showAndroids()
            refreshAndroidApps()
        }
    }

    // What the VM will get when it starts, shown while it is down.
    private static func resting(_ settings: Settings) -> MachineUsage {
        MachineUsage(cpu: 0, cpuCount: settings.cpus, memory: 0, memoryLimit: Int64(settings.memoryMiB) << 20)
    }

    private static var controlSocketExists: Bool { FileManager.default.fileExists(atPath: Paths.controlSocket.path) }

    private static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: Paths.isInstalledHome ? Paths.launchAgent.path : Paths.dockerSocket.path)
    }

    // MARK: Start and stop

    func start() {
        guard state == .idle || state == .stopped else { return }
        guard Self.isInstalled else {
            state = .notInstalled
            return
        }
        Task {
            do {
                try await wake()
                // Docker answered but tugd's control socket is not there: nothing will move us on from starting.
                if greeting == nil && session == nil { giveUp() }
            } catch {
                fail(error)
            }
        }
    }

    // launchd starts tugd for the first client on Docker's socket, as for any docker command.
    private func wake() async throws {
        guard !Self.controlSocketExists else { return }
        state = .starting
        do {
            _ = try await mirror.docker.data(.get, "/_ping", route: .active)
        } catch {
            state = .stopped
            settle()
            throw EngineError.didNotStart
        }
        connect()
    }

    func stop() {
        guard state == .running else { return }
        state = .stopping
        Task {
            do {
                try await ControlClient().stop()
            } catch {
                fail(error)
                state = session == nil ? .stopped : .running
            }
        }
    }

    // Asks only a tugd that is already up, so quitting never boots the VM. The task ends when tugd has exited.
    func stopForQuit() -> Task<Void, Never>? {
        guard Self.controlSocketExists else { return nil }
        state = .stopping
        return Task { try? await ControlClient().stop() }
    }

    func reload() {
        mirror.reload()
    }

    // MARK: Containers

    func perform(_ action: ContainerAction, on ids: [Container.ID]) {
        let expected: ContainerState = switch action {
        case .start: .starting
        case .stop, .remove: .stopping
        case .restart: .restarting
        }
        mirror.expect(expected, for: ids)
        let (method, path): (Docker.Method, (Container.ID) -> String) = switch action {
        case .start: (.post, { "/containers/\($0)/start" })
        case .stop: (.post, { "/containers/\($0)/stop" })
        case .restart: (.post, { "/containers/\($0)/restart" })
        case .remove: (.delete, { "/containers/\($0)?force=1" })
        }
        for id in ids {
            Task {
                do {
                    try await mirror.docker.send(method, path(id))
                } catch {
                    fail(error)
                }
                mirror.refresh([id])
            }
        }
    }

    func setClock(_ offset: TimeInterval?, for target: ClockTarget) {
        let seconds = Int64((offset ?? 0).rounded())
        let time = seconds < 0 ? "\(seconds)s" : "+\(seconds)s"
        let destination: TugCore.ClockTarget = switch target {
        // tugd reports by name, and so the engine's messages name the container as the user knows it.
        case .container(let id): .container(mirror.containers.value?.first { $0.id == id }?.name ?? id)
        case .project(let name): .project(name)
        case .machine(let name): .machine(name)
        }
        Task {
            do {
                let changes = try await ControlClient().setClock(time, of: destination)
                guard case .container = target else { return await refreshMachines() }
                var facts = mirror.facts
                for clock in changes.clocks { facts.clocks[clock.name] = clock.offsetSeconds }
                mirror.facts = facts
            } catch {
                fail(error)
            }
        }
    }

    // Docker sets a translator when it creates a container, so changing one means recreating it; the app does not.
    func setTranslator(_ translator: Translator, for container: Container.ID) {}

    func showUsage(of containers: Set<Container.ID>) {
        meter.show(containers)
    }

    func logs(of container: Container.ID) -> AsyncStream<[LogLine]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [LogLine].self, bufferingPolicy: .bufferingNewest(64))
        let following = Task { await ContainerLogs(docker: mirror.docker, starts: mirror.starts, container: container).follow(into: continuation) }
        continuation.onTermination = { _ in following.cancel() }
        return stream
    }

    func stats(of container: Container.ID) -> AsyncStream<Usage> {
        meter.watch(container)
    }

    func files(of container: Container.ID) async -> [FileNode] { [] }

    // MARK: Images, volumes, networks

    func pull(_ reference: String) -> AsyncStream<PullProgress> {
        let (stream, continuation) = AsyncStream.makeStream(of: PullProgress.self, bufferingPolicy: .bufferingNewest(4))
        let pulling = Task { [docker = mirror.docker] in
            var progress = PullProgress(reference: reference, layers: [])
            do {
                for try await line in docker.lines(.post, "/images/create?\(ImagePull.query(for: reference))", route: .active) {
                    guard let message = try? JSONDecoder().decode(DockerRecords.PullMessage.self, from: line) else { continue }
                    ImagePull.apply(message, to: &progress)
                    continuation.yield(progress)
                    if progress.failure != nil { break }
                }
            } catch {
                progress.failure = "\(error)"
            }
            progress.finished = true
            continuation.yield(progress)
            continuation.finish()
        }
        continuation.onTermination = { _ in pulling.cancel() }
        return stream
    }

    func removeImages(_ ids: [ContainerImage.ID]) {
        run(ids.map { "/images/\($0)" }, .delete)
    }

    func removeVolumes(_ names: [Volume.ID]) {
        run(names.map { "/volumes/\($0.urlQueryValue)" }, .delete)
    }

    func removeNetworks(_ names: [Network.ID]) {
        run(names.map { "/networks/\($0.urlQueryValue)" }, .delete)
    }

    // The app's prune removes what no container uses, as its confirmation says: tagged images and named volumes too.
    func pruneImages() {
        run(["/images/prune?filters=" + #"{"dangling":["false"]}"#.urlQueryValue], .post)
    }

    func pruneVolumes() {
        run(["/volumes/prune?filters=" + #"{"all":["true"]}"#.urlQueryValue], .post)
    }

    func pruneNetworks() {
        run(["/networks/prune"], .post)
    }

    private func run(_ paths: [String], _ method: Docker.Method) {
        for path in paths {
            Task {
                do {
                    try await mirror.docker.send(method, path)
                } catch {
                    fail(error)
                }
            }
        }
    }

    // MARK: Machines

    func perform(_ action: MachineAction, on name: Machine.ID) {
        let request: MachineRequest = switch action {
        case .start: .start(name)
        case .stop: .stop(name)
        case .delete: .delete(name)
        }
        change(name, to: action.busy, asking: request)
    }

    func createMachine(_ recipe: MachineRecipe) {
        newMachines[recipe.name] = Machine(name: recipe.name, image: recipe.image.rawValue, arch: recipe.arch, state: .creating,
                                           clock: .followsMac, memory: nil)
        change(recipe.name, to: .creating, asking: .create(name: recipe.name, image: recipe.image.rawValue, arch: recipe.arch,
                                                           user: machineUserName, clock: nil))
    }

    private func change(_ name: Machine.ID, to status: MachineStatus, asking request: MachineRequest) {
        machineWork[name] = status
        showMachines()
        Task {
            do {
                try await wake()
                _ = try await ControlClient().machines(request)
            } catch {
                fail(error)
            }
            machineWork[name] = nil
            newMachines[name] = nil
            await refreshMachines()
        }
    }

    // While the engine is down the list is the one tugd last saved, so showing machines never boots the VM.
    private func refreshMachines() async {
        do {
            listedMachines = try await ControlClient().machines(.list).machines ?? []
        } catch ControlError.notRunning {
            listedMachines = KnownMachines.whileStopped()
        } catch {
            return
        }
        showMachines()
    }

    private func showMachines() {
        let listed = listedMachines.map { info in
            Machine(name: info.name, image: info.image, arch: info.arch, state: machineWork[info.name] ?? (info.isRunning ? .running : .stopped),
                    clock: info.offsetSeconds == 0 ? .followsMac : .shifted(by: TimeInterval(info.offsetSeconds)), memory: info.memoryBytes)
        }
        let waiting = newMachines.values.filter { new in !listed.contains { $0.name == new.name } }
        machines = (listed + waiting).sorted { $0.name < $1.name }
    }

    // MARK: Android

    func perform(_ action: AndroidAction, on name: AndroidInstance.ID) {
        androidWork[name] = action.busy
        showAndroids()
        Task {
            do {
                try await wake()
                _ = try await ControlClient().android(action.request(for: name))
            } catch {
                fail(error)
            }
            androidWork[name] = nil
            if let listed = try? await ControlClient().android(.list).androids { listedAndroids = listed }
            showAndroids()
        }
    }

    // Through the instance's window session, as an APK dropped on one of its windows.
    func install(_ apks: [URL], on name: AndroidInstance.ID) {
        Task {
            do {
                let sessions = try await ControlClient().apps(.windows).sessions ?? []
                guard let session = sessions.first(where: { $0.android == name }) else { throw AndroidError.noWindowSession(name) }
                for apk in apks {
                    _ = try await ControlClient().android(.install(session: session.id, file: apk.absoluteString))
                }
            } catch {
                fail(error)
            }
        }
    }

    private func showAndroids() {
        let listed = listedAndroids.map { info in
            AndroidInstance(name: info.name, state: androidWork[info.name] ?? AndroidStatus(reported: info.state), adbPort: info.adbPort,
                            memory: info.memoryBytes)
        }
        let new = androidWork.filter { name, _ in !listed.contains { $0.name == name } }
            .map { AndroidInstance(name: $0.key, state: $0.value, adbPort: 0) }
        androids = (listed + new).sorted { $0.name < $1.name }
    }

    // Launchers change only when Android installs or removes an app, so the folder is read again only when it changed.
    private func refreshAndroidApps() {
        let readAt = appsReadAt
        Task {
            guard let (changedAt, apps) = await Self.androidApps(changedSince: readAt) else { return }
            appsReadAt = changedAt
            androidApps = apps
        }
    }

    @concurrent
    private static func androidApps(changedSince readAt: Date?) async -> (Date, [AndroidApp])? {
        let changedAt = (try? FileManager.default.attributesOfItem(atPath: Paths.appLaunchers.path))?[.modificationDate] as? Date ?? .distantPast
        guard changedAt != readAt else { return nil }
        return (changedAt, AndroidApp.installed())
    }

    // MARK: Desktop VMs

    func perform(_ action: VMAction, on vm: VirtualMachine.ID) {
        vms.perform(action, on: vm)
    }

    func createVM(_ recipe: VMRecipe) {
        vms.create(recipe)
    }

    func cancelCreation(of vm: VirtualMachine.ID) {
        vms.cancelCreation(of: vm)
    }

    func change(_ vm: VirtualMachine.ID, to choices: VMChoices) {
        vms.change(vm, to: choices)
    }

    // MARK: Settings and failures

    private func saveSettings() {
        do {
            try savedSettings.save()
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: any Error) {
        failure = EngineFailure(text: "\(error)")
    }
}

private extension EngineSettings {
    init(_ settings: Settings) {
        self.init(cpus: settings.cpus, memoryGiB: max(1, settings.memoryMiB / 1_024), translator: settings.x86 == .qemu ? .qemu : .fex,
                  portsOnAllAddresses: settings.portsOnAllAddresses, subnet: settings.subnet ?? "", idleStopSeconds: settings.idleStopSeconds)
    }

    func applied(to settings: Settings) -> Settings {
        var changed = settings
        changed.cpus = cpus
        if memoryGiB != max(1, settings.memoryMiB / 1_024) { changed.memoryMiB = memoryGiB * 1_024 }
        changed.x86 = translator == .qemu ? .qemu : .fex
        changed.portsOnAllAddresses = portsOnAllAddresses
        let subnet = subnet.trimmingCharacters(in: .whitespaces)
        changed.subnet = subnet.isEmpty ? nil : subnet
        changed.idleStopSeconds = idleStopSeconds
        return changed
    }
}

private enum AndroidError: Error, CustomStringConvertible {
    case noWindowSession(String)

    var description: String {
        switch self {
        case .noWindowSession(let name): "Start \(name) to install an APK in it."
        }
    }
}

private enum EngineError: Error, CustomStringConvertible {
    case didNotStart

    var description: String {
        "The engine did not start. Nothing answers on \((Paths.dockerSocket.path as NSString).abbreviatingWithTildeInPath); `tug install` sets that up."
    }
}
