import Foundation
import Observation
import TugCore

@Observable
final class StubEngine: Engine {
    let isDemo = true
    let canSwitchTranslator = true
    let canListFiles = true
    let settingsWaitForRestart = false
    let failure: EngineFailure? = nil
    private(set) var scenario = Scenario.realStack
    private(set) var state = EngineState.running
    private(set) var machine = MachineUsage(cpu: 0, cpuCount: 4, memory: 0, memoryLimit: 8 << 30)
    private(set) var containers: Loadable<[Container]> = .loading
    private(set) var usage: [Container.ID: Usage] = [:]
    private(set) var images: Loadable<[ContainerImage]> = .loading
    private(set) var volumes: Loadable<[Volume]> = .loading
    private(set) var networks: Loadable<[Network]> = .loading
    private(set) var machines: [Machine] = []
    private(set) var virtualMachines: [VirtualMachine] = []
    private(set) var androids: [AndroidInstance] = []
    private(set) var androidApps: [AndroidApp] = []
    let vmLimits = VMLimits(macCPUs: 12, macMemoryBytes: 36 << 30)
    var settings = EngineSettings(subnet: "192.168.205.0") {
        didSet { machine.cpuCount = settings.cpus; machine.memoryLimit = Int64(settings.memoryGiB) << 30 }
    }

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var second = 0.0
    @ObservationIgnored private var parked: [Container] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init() {
        show(.realStack)
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    func show(_ scenario: Scenario) {
        self.scenario = scenario
        generation += 1
        usage = [:]
        showDesktops(for: scenario)
        switch scenario {
        case .realStack, .crowd, .worstCase, .empty, .failing, .vmDownloads:
            state = .running
            setLists(.loading)
            later(0.7) { $0.fill(from: scenario) }
        case .idle, .stopped:
            state = scenario == .idle ? .idle : .stopped
            setLists(.loading)
            parked = StubStack.containers
        case .starting:
            state = .starting
            setLists(.loading)
            later(4) { $0.state = .running }
            later(4.8) { $0.fill(from: .realStack) }
        }
    }

    func start() {
        guard state == .stopped || state == .idle else { return }
        state = .starting
        later(2.6) { $0.state = .running }
        later(3.2) { engine in
            engine.fill(from: .realStack)
            if !engine.parked.isEmpty { engine.containers = .loaded(engine.parked) }
        }
    }

    func stop() {
        guard state == .running, var list = containers.value else { return }
        state = .stopping
        for index in list.indices where list[index].state.isRunning || list[index].state.isBusy {
            list[index].state = .stopping
        }
        containers = .loaded(list)
        later(1.8) { engine in
            engine.parked = (engine.containers.value ?? []).map { container in
                var resting = container
                if resting.state == .stopping { resting.state = .running }
                return resting
            }
            engine.state = .stopped
            engine.usage = [:]
            engine.setLists(.loading)
            engine.machines = engine.machines.map(\.resting)
            engine.androids = []
        }
    }

    func reload() {
        setLists(.loading)
        later(1) { $0.fill(from: .realStack) }
    }

    func perform(_ action: ContainerAction, on ids: [Container.ID]) {
        for id in ids {
            switch action {
            case .start:
                update(id) { container in
                    guard container.state.canStart else { return }
                    container.state = .starting
                    container.platform = container.platform.started
                }
                later(1.1 + jitter(id)) { $0.update(id) { if $0.state == .starting { $0.state = .running } } }
            case .stop:
                update(id) { if $0.state.isRunning || $0.state == .restarting { $0.state = .stopping } }
                later(1.4 + jitter(id)) { $0.update(id) { if $0.state == .stopping { $0.state = .exited(code: 0) } } }
            case .restart:
                update(id) { container in
                    container.state = .restarting
                    container.clock = container.labelClock
                    container.platform = container.platform.started
                }
                later(2 + jitter(id)) { $0.update(id) { if $0.state == .restarting { $0.state = .running } } }
            case .remove:
                update(id) { if !$0.state.canStart { $0.state = .stopping } }
                later(0.6) { $0.forget(id) }
            }
        }
    }

    func setClock(_ offset: TimeInterval?, for target: ClockTarget) {
        let clock: ContainerClock = offset.map { $0 == 0 ? .followsMac : .shifted(by: $0) } ?? .followsMac
        if case .machine(let name) = target { return updateMachine(name) { $0.clock = clock } }
        guard var list = containers.value else { return }
        for index in list.indices where list[index].clock != .cannotShift {
            switch target {
            case .container(let id) where list[index].id == id: list[index].clock = clock
            case .project(let name) where list[index].project == name: list[index].clock = clock
            default: break
            }
        }
        containers = .loaded(list)
    }

    func setTranslator(_ translator: Translator, for id: Container.ID) {
        update(id) { container in
            guard case .x86(let running, _) = container.platform else { return }
            container.platform = .x86(running: running, nextStart: translator)
        }
    }

    func showUsage(of containers: Set<Container.ID>) {}

    func logs(of id: Container.ID) -> AsyncStream<[LogLine]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [LogLine].self)
        let task = Task { [weak self] in
            var random = SeededRandom(id)
            var nextID = 0
            guard let first = self?.container(id) else { return continuation.finish() }
            let pool = self?.scenario == .worstCase ? StubWorstCase.logLines : nil
            let history = StubLogs.lines(for: first, count: 240, from: 0, ending: .now, spacing: 9, pool: pool, random: &random)
            continuation.yield(history)
            nextID = history.count
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(Int.random(in: 250...1_800, using: &random)))
                guard let container = self?.container(id) else { break }
                guard container.state.isRunning || container.state == .restarting else { continue }
                let count = Int.random(in: 1...3, using: &random)
                let batch = StubLogs.lines(for: container, count: count, from: nextID, ending: .now, spacing: 0.05, pool: pool, random: &random)
                nextID += count
                continuation.yield(batch)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func stats(of id: Container.ID) -> AsyncStream<Usage> {
        let (stream, continuation) = AsyncStream.makeStream(of: Usage.self)
        let task = Task { [weak self] in
            guard let self, let container = container(id) else { return continuation.finish() }
            if container.state.isRunning {
                for back in stride(from: 90.0, to: 0, by: -1) { continuation.yield(sample(container, at: second - back)) }
            }
            while !Task.isCancelled {
                continuation.yield(usage[id] ?? Usage(cpu: 0, memory: 0))
                try? await Task.sleep(for: .seconds(1))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func files(of id: Container.ID) async -> [FileNode] {
        try? await Task.sleep(for: .milliseconds(350))
        return container(id).map(StubFiles.tree) ?? []
    }

    func pull(_ reference: String) -> AsyncStream<PullProgress> {
        let (stream, continuation) = AsyncStream.makeStream(of: PullProgress.self)
        var random = SeededRandom(reference)
        let layers = (0..<Int.random(in: 3...6, using: &random)).map { index in
            PullProgress.Layer(id: String(Noise.hex(reference + "\(index)").prefix(12)), size: Int64.random(in: 2...90, using: &random) << 20, done: 0)
        }
        let task = Task { [weak self] in
            var progress = PullProgress(reference: reference, layers: layers)
            while !progress.layers.allSatisfy({ $0.done >= $0.size }), !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(90))
                for index in progress.layers.indices {
                    let step = Int64.random(in: 0...(3 << 20), using: &random)
                    progress.layers[index].done = min(progress.layers[index].size, progress.layers[index].done + step)
                }
                continuation.yield(progress)
            }
            progress.finished = !Task.isCancelled
            continuation.yield(progress)
            if progress.isDone { self?.addPulledImage(reference, size: layers.reduce(0) { $0 + $1.size }) }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func removeImages(_ ids: [ContainerImage.ID]) {
        later(0.4) { engine in engine.images = engine.images.value.map { .loaded($0.filter { !ids.contains($0.id) }) } ?? engine.images }
    }

    func removeVolumes(_ names: [Volume.ID]) {
        later(0.4) { engine in engine.volumes = engine.volumes.value.map { .loaded($0.filter { !names.contains($0.id) }) } ?? engine.volumes }
    }

    func removeNetworks(_ names: [Network.ID]) {
        later(0.3) { engine in engine.networks = engine.networks.value.map { .loaded($0.filter { !names.contains($0.id) }) } ?? engine.networks }
    }

    func pruneImages() { removeImages(images.value?.filter(\.usedBy.isEmpty).map(\.id) ?? []) }
    func pruneVolumes() { removeVolumes(volumes.value?.filter(\.usedBy.isEmpty).map(\.id) ?? []) }
    func pruneNetworks() { removeNetworks(networks.value?.filter { $0.usedBy.isEmpty && !$0.isBuiltIn }.map(\.id) ?? []) }

    // MARK: Machines and desktop VMs

    func perform(_ action: MachineAction, on name: Machine.ID) {
        switch action {
        case .start:
            start()
            updateMachine(name) { $0.state = .starting }
            later(state.isUp ? 1.2 : 3.6) { $0.updateMachine(name) { $0.state = .running; $0.memory = 96 << 20 } }
        case .stop:
            updateMachine(name) { $0.state = .stopping }
            later(1.5) { $0.updateMachine(name) { $0.state = .stopped; $0.memory = nil } }
        case .delete:
            updateMachine(name) { $0.state = .deleting }
            later(0.8) { $0.machines.removeAll { $0.name == name } }
        }
    }

    func createMachine(_ recipe: MachineRecipe) {
        start()
        machines.append(Machine(name: recipe.name, image: recipe.image.rawValue, arch: recipe.arch, state: .creating, clock: .followsMac))
        machines.sort { $0.name < $1.name }
        later(recipe.arch == "amd64" ? 9 : 5) { $0.updateMachine(recipe.name) { $0.state = .running; $0.memory = 38 << 20 } }
    }

    func perform(_ action: VMAction, on name: VirtualMachine.ID) {
        guard let vm = virtualMachines.first(where: { $0.name == name }) else { return }
        switch action {
        case .open:
            guard vm.state != .running else { return }
            updateVM(name) { $0.state = .opening }
            later(vm.state == .suspended ? 1.2 : 2.4) { $0.updateVM(name) { $0.state = .running } }
        case .suspend:
            updateVM(name) { $0.state = .suspending }
            later(2.2) { $0.updateVM(name) { $0.state = .suspended } }
        case .shutDown where vm.state == .suspended:
            updateVM(name) { $0.state = .stopped }
        case .shutDown, .forceStop:
            updateVM(name) { $0.state = .shuttingDown }
            later(action == .forceStop ? 0.3 : 2.6) { $0.updateVM(name) { $0.state = .stopped } }
        case .delete:
            updateVM(name) { $0.state = .deleting }
            later(0.8) { $0.virtualMachines.removeAll { $0.name == name } }
        }
    }

    func createVM(_ recipe: VMRecipe) {
        let downloads = if case .download = recipe.installer { true } else { false }
        var vm = VirtualMachine(name: recipe.name, state: downloads ? .downloading(done: 0, total: 5_870 << 20) : .stopped, cpus: recipe.cpus,
                                memoryMiB: recipe.memoryMiB, sharp: true, diskBytes: Int64(recipe.diskBytes), diskUsedBytes: 0,
                                installer: nil, folder: URL.homeDirectory.appending(path: ".tug/vms/\(recipe.name)"))
        if case .file(let iso) = recipe.installer { vm.installer = (iso.path as NSString).abbreviatingWithTildeInPath }
        virtualMachines.append(vm)
        virtualMachines.sort { $0.name < $1.name }
    }

    func cancelCreation(of name: VirtualMachine.ID) {
        virtualMachines.removeAll { $0.name == name && $0.state.isBeingCreated }
    }

    func change(_ name: VirtualMachine.ID, to choices: VMChoices) {
        updateVM(name) { vm in
            if vm.state == .suspended && (choices.cpus != vm.cpus || choices.memoryMiB != vm.memoryMiB) { vm.state = .stopped }
            vm.cpus = choices.cpus
            vm.memoryMiB = choices.memoryMiB
            vm.sharp = choices.sharp
        }
    }

    private func showDesktops(for scenario: Scenario) {
        androids = StubAndroid.instances
        androidApps = StubAndroid.apps
        switch scenario {
        case .empty:
            machines = []
            virtualMachines = []
            androids = []
            androidApps = []
        case .worstCase:
            machines = StubDesktops.worstCaseMachines
            virtualMachines = StubDesktops.worstCaseVMs
            androids = StubAndroid.worstCaseInstances
            androidApps = StubAndroid.worstCaseApps
        case .idle, .stopped:
            machines = StubDesktops.machines.map(\.resting)
            virtualMachines = StubDesktops.virtualMachines
            androids = []
        case .vmDownloads:
            machines = StubDesktops.machines
            virtualMachines = (StubDesktops.virtualMachines + [StubDesktops.downloading, StubDesktops.failedDownload]).sorted { $0.name < $1.name }
        default:
            machines = StubDesktops.machines
            virtualMachines = StubDesktops.virtualMachines
        }
    }

    // A download moves on by about 45 MB a second.
    private func advanceDownloads() {
        for vm in virtualMachines {
            guard case .downloading(let done, let total?) = vm.state else { continue }
            let next = min(total, done + Int64.random(in: 30...60) << 20)
            updateVM(vm.name) { $0.state = next < total ? .downloading(done: next, total: total) : .stopped }
        }
    }

    // MARK: Android

    func perform(_ action: AndroidAction, on name: AndroidInstance.ID) {
        start()
        let wait = state.isUp ? 1.2 : 3.6
        guard androids.contains(where: { $0.name == name }) else {
            androids.append(AndroidInstance(name: name, state: .starting, adbPort: 15_565 + androids.count))
            androids.sort { $0.name < $1.name }
            later(wait + 6) { engine in
                engine.updateAndroid(name) { $0.state = .running; $0.memory = 1_310 << 20 }
                engine.androidApps += StubAndroid.defaultApps(in: name)
            }
            return
        }
        updateAndroid(name) { $0.state = action.busy }
        if action == .delete {
            return later(wait) { engine in
                engine.androids.removeAll { $0.name == name }
                engine.androidApps.removeAll { $0.instance == name }
            }
        }
        later(action == .freeze || action == .thaw ? 0.4 : wait) { engine in
            engine.updateAndroid(name) { android in
                switch action {
                case .start, .thaw: android.state = .running; android.memory = 1_290 << 20
                case .freeze: android.state = .frozen; android.memory = 92 << 20
                case .stop, .delete: android.state = .stopped; android.memory = nil
                }
            }
        }
    }

    func install(_ apks: [URL], on name: AndroidInstance.ID) {
        later(2) { engine in
            engine.androidApps += apks.map { StubAndroid.app($0.deletingPathExtension().lastPathComponent, in: name) }
        }
    }

    private func updateAndroid(_ name: AndroidInstance.ID, _ change: (inout AndroidInstance) -> Void) {
        guard let index = androids.firstIndex(where: { $0.name == name }) else { return }
        change(&androids[index])
    }

    private func updateMachine(_ name: Machine.ID, _ change: (inout Machine) -> Void) {
        guard let index = machines.firstIndex(where: { $0.name == name }) else { return }
        change(&machines[index])
    }

    private func updateVM(_ name: VirtualMachine.ID, _ change: (inout VirtualMachine) -> Void) {
        guard let index = virtualMachines.firstIndex(where: { $0.name == name }) else { return }
        change(&virtualMachines[index])
    }

    private func fill(from scenario: Scenario) {
        switch scenario {
        case .failing:
            setLists(.failed("tugd did not answer on ~/.tug/docker.sock within 5 seconds."))
        case .worstCase:
            containers = .loaded(StubWorstCase.containers)
            images = .loaded(StubWorstCase.images)
            volumes = .loaded(StubWorstCase.volumes)
            networks = .loaded(StubWorstCase.networks)
        case .empty:
            containers = .loaded([])
            images = .loaded([])
            volumes = .loaded([])
            networks = .loaded(StubStack.networks.filter(\.isBuiltIn).map { var network = $0; network.usedBy = []; return network })
        default:
            containers = .loaded(scenario == .crowd ? StubCrowd.containers : StubStack.containers)
            images = .loaded(StubStack.images)
            volumes = .loaded(StubStack.volumes)
            networks = .loaded(StubStack.networks)
        }
        tick()
    }

    private func setLists(_ value: Loadable<Never>) {
        func cast<T>() -> Loadable<T> {
            switch value {
            case .loading: .loading
            case .failed(let message): .failed(message)
            }
        }
        containers = cast()
        images = cast()
        volumes = cast()
        networks = cast()
    }

    private func tick() {
        second += 1
        advanceDownloads()
        guard state == .running || state == .stopping, let list = containers.value else {
            machine.cpu = 0
            machine.memory = 0
            return
        }
        var next: [Container.ID: Usage] = [:]
        for container in list where !container.state.canStart {
            var sample = sample(container, at: second)
            if container.state.isBusy { sample.cpu = min(100, sample.cpu * 4 + 20) }
            next[container.id] = sample
        }
        usage = next
        let total = next.values.reduce(0) { $0 + $1.cpu }
        machine.cpu = min(100, total / Double(machine.cpuCount) + 1.2)
        machine.memory = min(machine.memoryLimit - (180 << 20), next.values.reduce(Int64(380) << 20) { $0 + $1.memory })
    }

    private func sample(_ container: Container, at second: Double) -> Usage {
        let workload = Workload(image: container.image)
        let seed = Noise.hash(container.id)
        let time = second / 5
        let cpu = workload.cpu.lowerBound + (workload.cpu.upperBound - workload.cpu.lowerBound) * pow(Noise.smooth(seed, at: time), 2)
        let memoryMiB = workload.memoryMiB.lowerBound + (workload.memoryMiB.upperBound - workload.memoryMiB.lowerBound) * Noise.smooth(seed &+ 1, at: time / 4)
        return Usage(cpu: cpu, memory: Int64(memoryMiB * 1_048_576),
                     networkIn: 40 * pow(Noise.smooth(seed &+ 2, at: time), 3), networkOut: 25 * pow(Noise.smooth(seed &+ 3, at: time), 3),
                     diskRead: 6 * pow(Noise.smooth(seed &+ 4, at: time), 4), diskWrite: 12 * pow(Noise.smooth(seed &+ 5, at: time), 4),
                     time: Date(timeIntervalSinceNow: second - self.second))
    }

    private func container(_ id: Container.ID) -> Container? {
        containers.value?.first { $0.id == id }
    }

    private func update(_ id: Container.ID, _ change: (inout Container) -> Void) {
        guard var list = containers.value, let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        containers = .loaded(list)
    }

    private func forget(_ id: Container.ID) {
        guard let removed = container(id) else { return }
        containers = containers.value.map { .loaded($0.filter { $0.id != id }) } ?? containers
        images = images.value.map { .loaded($0.map { var image = $0; image.usedBy.removeAll { $0 == removed.name }; return image }) } ?? images
        volumes = volumes.value.map { .loaded($0.map { var volume = $0; volume.usedBy.removeAll { $0 == removed.name }; return volume }) } ?? volumes
        networks = networks.value.map { .loaded($0.map { var network = $0; network.usedBy.removeAll { $0 == removed.name }; return network }) } ?? networks
    }

    private func addPulledImage(_ reference: String, size: Int64) {
        guard var list = images.value else { return }
        let parts = reference.split(separator: ":", maxSplits: 1).map(String.init)
        let repository = parts[0]
        let tag = parts.count > 1 ? parts[1] : "latest"
        list.removeAll { $0.repository == repository && $0.tags == [tag] }
        list.insert(ContainerImage(id: "sha256:" + Noise.hex(reference), repository: repository, tags: [tag], size: size,
                                   created: .now.addingTimeInterval(-86_400 * 3), architecture: "arm64", usedBy: []), at: 0)
        images = .loaded(list)
    }

    private func jitter(_ id: Container.ID) -> Double {
        Double(Noise.hash(id) % 600) / 1_000
    }

    private func later(_ seconds: Double, _ change: @escaping (StubEngine) -> Void) {
        let started = generation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, generation == started else { return }
            change(self)
        }
    }
}

private extension Container {
    var labelClock: ContainerClock { labels["tug.clock"] == "none" ? .cannotShift : .followsMac }
}

private extension Machine {
    var resting: Machine {
        var stopped = self
        stopped.state = .stopped
        stopped.memory = nil
        return stopped
    }
}

private extension Platform {
    var started: Platform {
        if case .x86(_, let next) = self { return .x86(running: next, nextStart: next) }
        return self
    }
}
