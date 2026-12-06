import Foundation

protocol Engine: AnyObject, Observable {
    var state: EngineState { get }
    var machine: MachineUsage { get }
    var containers: Loadable<[Container]> { get }
    var usage: [Container.ID: Usage] { get }
    var images: Loadable<[ContainerImage]> { get }
    var volumes: Loadable<[Volume]> { get }
    var networks: Loadable<[Network]> { get }
    var settings: EngineSettings { get set }

    func start()
    func stop()
    func reload()

    func perform(_ action: ContainerAction, on containers: [Container.ID])
    func setClock(_ offset: TimeInterval?, for target: ClockTarget)
    func setTranslator(_ translator: Translator, for container: Container.ID)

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
