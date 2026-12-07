import Foundation
import Observation
import TugCore

// Desktop VMs, read from their folders and control sockets; they need no engine. The folders are watched, and so is
// each running VM's process, so a change made from the CLI or by closing a VM window shows at once.
@Observable
final class VMShelf {
    private(set) var machines: [VirtualMachine] = []

    @ObservationIgnored private var busy: [String: Busy] = [:]
    @ObservationIgnored private var creations: [String: Creation] = [:]
    @ObservationIgnored private var watches: [any DispatchSourceProtocol] = []
    @ObservationIgnored private let later = Later()
    @ObservationIgnored private let fail: (any Error) -> Void

    private struct Busy {
        let status: VMStatus
        let from: VMState
        let until: ContinuousClock.Instant
    }

    private struct Creation {
        let recipe: VMRecipe
        var status: VMStatus
        var work: Task<Void, Never>?
    }

    init(fail: @escaping (any Error) -> Void) {
        self.fail = fail
        reload()
    }

    func reload() {
        let found = VMStore.all()
        let now = ContinuousClock.now
        busy = busy.filter { name, busy in busy.until > now && found.first { $0.name == name }.map { $0.state == busy.from } ?? false }
        let failed = creations.filter { name, _ in !found.contains { $0.name == name } }.map { name, creation in
            VirtualMachine(name: name, state: creation.status, cpus: creation.recipe.cpus, memoryMiB: creation.recipe.memoryMiB, sharp: true,
                           diskBytes: Int64(creation.recipe.diskBytes), diskUsedBytes: 0, installer: nil, folder: VMStore.newVM(named: name).folder)
        }
        machines = (found.compactMap(describe) + failed).sorted { $0.name < $1.name }
        watch(found)
        if let soonest = busy.values.map(\.until).min() {
            later.once("busy ends", after: now.duration(to: soonest) + .milliseconds(50)) { [weak self] in self?.reload() }
        }
    }

    // MARK: Actions

    func perform(_ action: VMAction, on name: String) {
        if action == .delete, creations[name] != nil { return cancelCreation(of: name) }
        guard let vm = try? VMStore.vm(named: name) else { return reload() }
        switch action {
        case .open where vm.isRunning:
            run(on: name) { _ = try vm.ask(.show) }
        case .open:
            guard let app = InstalledTug.vmApp else { return fail(VMError.refused("Tug VM.app is not installed; run tug install")) }
            mark(name, .opening, from: vm.state, for: .seconds(120))
            run(on: name) { try vm.launch(helper: app, headless: false) } then: { _ = try await vm.firstAnswer() }
        case .suspend:
            mark(name, .suspending, from: .running, for: .seconds(120))
            run(on: name) { _ = try vm.ask(.suspend, waitingUpTo: .seconds(120)) }
        case .shutDown where vm.state == .suspended:
            run(on: name) { try vm.discardSavedState() }
        case .shutDown, .forceStop:
            mark(name, .shuttingDown, from: .running, for: .seconds(action == .forceStop ? 10 : 60))
            run(on: name) { _ = try vm.ask(.stop(force: action == .forceStop)) }
        case .delete:
            mark(name, .deleting, from: vm.state, for: .seconds(60))
            run(on: name) { try VMStore.delete(vm) }
        }
    }

    func change(_ name: String, to settings: VMSettingsChange) {
        do {
            try VMStore.vm(named: name).change(to: settings, discardingSavedState: true)
        } catch {
            fail(error)
        }
        reload()
    }

    // A download or a check takes a while, so the new VM shows its progress in the list until it is ready.
    func create(_ recipe: VMRecipe) {
        let name = recipe.name
        let work = Task {
            do {
                _ = try await VMStore.create(recipe) { step in
                    Task { @MainActor in self.show(step, creating: name) }
                }
                creations[name] = nil
            } catch is CancellationError {
                creations[name] = nil
            } catch where creations[name] != nil {
                creations[name]?.status = .failed("\(error)")
                creations[name]?.work = nil
            } catch {
                fail(error)
            }
            reload()
        }
        let first: VMStatus? = switch recipe.installer {
        case .download: .downloading(done: 0, total: nil)
        case .file: recipe.sha256 == nil ? nil : .checking
        }
        if let first { creations[name] = Creation(recipe: recipe, status: first, work: work) }
        reload()
    }

    func cancelCreation(of name: String) {
        guard let creation = creations[name] else { return }
        if let work = creation.work { return work.cancel() }
        creations[name] = nil
        reload()
    }

    private func show(_ step: VMCreationStep, creating name: String) {
        guard creations[name]?.work != nil else { return }
        creations[name]?.status = switch step {
        case .downloading(let done, let total): .downloading(done: done, total: total)
        case .checking: .checking
        }
        reload()
    }

    private func mark(_ name: String, _ status: VMStatus, from state: VMState, for limit: Duration) {
        busy[name] = Busy(status: status, from: state, until: .now + limit)
        reload()
    }

    // The control socket waits for answers and a delete removes gigabytes, so the work runs off the main thread.
    private func run(on name: String, _ work: @escaping @Sendable () throws -> Void,
                     then waiting: @escaping @Sendable () async throws -> Void = {}) {
        Task {
            do {
                try await Self.offMain(work)
                try await waiting()
            } catch {
                busy[name] = nil
                fail(error)
            }
            reload()
        }
    }

    @concurrent
    private static func offMain(_ work: @Sendable () throws -> Void) async throws {
        try work()
    }

    // MARK: Reading

    private func describe(_ vm: DesktopVM) -> VirtualMachine? {
        guard let settings = try? vm.settings() else { return nil }
        let disk = try? vm.disk.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
        let resting: VMStatus = switch vm.state {
        case .running: .running
        case .suspended: .suspended
        case .stopped: vm.wasNotShutDown ? .crashed : .stopped
        }
        return VirtualMachine(name: vm.name, state: creations[vm.name]?.status ?? busy[vm.name]?.status ?? resting,
                              cpus: settings.cpus, memoryMiB: settings.memoryMiB, sharp: settings.sharp,
                              diskBytes: Int64(disk?.fileSize ?? 0), diskUsedBytes: Int64(disk?.totalFileAllocatedSize ?? 0),
                              installer: vm.needsInstaller ? settings.installer : nil, folder: vm.folder)
    }

    // A VM window that is killed leaves its files as they were, so its process is watched as well as its folder.
    private func watch(_ vms: [DesktopVM]) {
        watches.forEach { $0.cancel() }
        watches = ([VMStore.folder] + vms.map(\.folder)).compactMap(Self.folderWatch)
        for vm in vms where vm.isRunning {
            guard let text = try? String(contentsOf: vm.helperLock, encoding: .utf8), let pid = Int32(text) else { continue }
            let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            exit.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
            exit.resume()
            watches.append(exit)
        }
        for source in watches.compactMap({ $0 as? any DispatchSourceFileSystemObject }) {
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
            source.resume()
        }
    }

    private static func folderWatch(_ folder: URL) -> (any DispatchSourceFileSystemObject)? {
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setCancelHandler { close(descriptor) }
        return source
    }

    private func changed() {
        later.once("reload", after: .milliseconds(100)) { [weak self] in self?.reload() }
    }
}
