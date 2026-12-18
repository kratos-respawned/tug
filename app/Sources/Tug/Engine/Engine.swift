import Foundation
import TugCore

protocol Engine: AnyObject, Observable {
    var isDemo: Bool { get }
    var state: EngineState { get }
    var machine: MachineUsage { get }
    var containers: Loadable<[Container]> { get }
    var usage: [Container.ID: Usage] { get }
    var images: Loadable<[ContainerImage]> { get }
    var volumes: Loadable<[Volume]> { get }
    var networks: Loadable<[Network]> { get }
    var settings: EngineSettings { get set }
    var settingsWaitForRestart: Bool { get }
    var failure: EngineFailure? { get }
    var canSwitchTranslator: Bool { get }
    var canListFiles: Bool { get }
    var machines: [Machine] { get }
    var virtualMachines: [VirtualMachine] { get }
    var vmLimits: VMLimits { get }
    var androids: [AndroidInstance] { get }
    var androidApps: [AndroidApp] { get }

    func start()
    func stop()
    func reload()

    func perform(_ action: ContainerAction, on containers: [Container.ID])
    func setClock(_ offset: TimeInterval?, for target: ClockTarget)
    func setTranslator(_ translator: Translator, for container: Container.ID)
    // The containers whose CPU and memory are on screen; only those are measured.
    func showUsage(of containers: Set<Container.ID>)

    func logs(of container: Container.ID) -> AsyncStream<[LogLine]>
    func stats(of container: Container.ID) -> AsyncStream<Usage>
    func files(of container: Container.ID) async -> [FileNode]

    func pull(_ reference: String) -> AsyncStream<PullProgress>
    func removeImages(_ ids: [ContainerImage.ID])
    func removeVolumes(_ names: [Volume.ID])
    func removeNetworks(_ names: [Network.ID])
    func pruneImages()
    func pruneVolumes()
    func pruneNetworks()

    // Starting, creating or deleting a machine may boot the engine; listing never does.
    func perform(_ action: MachineAction, on machine: Machine.ID)
    func createMachine(_ recipe: MachineRecipe)

    func perform(_ action: VMAction, on vm: VirtualMachine.ID)
    func createVM(_ recipe: VMRecipe)
    // Stops a download, or clears a creation that failed.
    func cancelCreation(of vm: VirtualMachine.ID)
    func change(_ vm: VirtualMachine.ID, to choices: VMChoices)

    // Starting a name that does not exist yet creates it; any action boots the engine.
    func perform(_ action: AndroidAction, on android: AndroidInstance.ID)
    func install(_ apks: [URL], on android: AndroidInstance.ID)
}

nonisolated struct EngineFailure: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
}
