import Foundation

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
}

nonisolated struct EngineFailure: Identifiable, Equatable, Sendable {
    let id = UUID()
    let text: String
}
