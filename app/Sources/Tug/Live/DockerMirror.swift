import Foundation
import Observation

// Docker's lists, loaded once and then kept current from /events, through tugd's quiet route.
@Observable
final class DockerMirror {
    private(set) var containers: Loadable<[Container]> = .loading
    private(set) var images: Loadable<[ContainerImage]> = .loading
    private(set) var volumes: Loadable<[Volume]> = .loading
    private(set) var networks: Loadable<[Network]> = .loading

    @ObservationIgnored let docker = Docker()
    @ObservationIgnored let starts = ContainerStarts()
    @ObservationIgnored var facts = TugFacts() {
        didSet { if facts != oldValue { publishContainers() } }
    }
    @ObservationIgnored var containersChanged: ([Container]) -> Void = { _ in }
    @ObservationIgnored var containerStarted: (Container.ID) -> Void = { _ in }

    @ObservationIgnored private var book = ContainerBook()
    @ObservationIgnored private var imageRecords: [DockerRecords.ImageSummary]?
    @ObservationIgnored private var architectures: [String: String] = [:]
    @ObservationIgnored private var architecturesAsked: Set<String> = []
    @ObservationIgnored private var volumeRecords: [DockerRecords.VolumeList.Volume]?
    @ObservationIgnored private var volumeSizes: [String: Int64]?
    @ObservationIgnored private var networkRecords: [DockerRecords.NetworkSummary]?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var isFetchingDetails = false
    @ObservationIgnored private var hasListedContainers = false
    // Bumped on every stop, so replies that arrive after it are dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let later = Later()

    func start() {
        guard following == nil else { return }
        following = Task { await follow() }
    }

    func stop() {
        generation += 1
        hasListedContainers = false
        following?.cancel()
        following = nil
        later.cancelAll()
        starts.releaseAll()
        book = ContainerBook()
        imageRecords = nil
        volumeRecords = nil
        volumeSizes = nil
        networkRecords = nil
        containers = .loading
        images = .loading
        volumes = .loading
        networks = .loading
    }

    func reload() {
        stop()
        start()
    }

    func expect(_ state: ContainerState, for ids: [Container.ID]) {
        ids.forEach { book.expect(state, for: $0) }
        publishContainers()
    }

    func refresh(_ ids: [Container.ID]) {
        ids.forEach { book.needDetails(of: $0) }
        fetchDetails()
    }

    // Subscribes before listing, so nothing that happens in between is missed.
    private func follow() async {
        let filters = #"{"type":["container","image","volume","network"]}"#
        var wait = Duration.milliseconds(500)
        while !Task.isCancelled {
            do {
                let response = try await docker.open(.get, "/events?filters=\(filters.urlQueryValue)", route: .quiet)
                wait = .milliseconds(500)
                loadAll()
                var lines = JSONLines()
                for try await piece in response.body {
                    for line in lines.feed(piece) {
                        if let event = try? JSONDecoder().decode(DockerRecords.Event.self, from: line) { handle(event) }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
            }
            try? await Task.sleep(for: wait)
            wait = min(wait * 2, .seconds(15))
        }
    }

    private func loadAll() {
        Task { await loadContainers() }
        Task { await loadImages() }
        Task { await loadVolumes() }
        Task { await loadNetworks() }
    }

    private func handle(_ event: DockerRecords.Event) {
        guard let id = event.Actor?.ID, let action = event.Action else { return }
        switch event.Type {
        case "container":
            book.apply(ContainerEvent(id: id, action: action, attributes: event.Actor?.Attributes ?? [:]))
            if action == "start" {
                starts.started(id)
                containerStarted(id)
            }
            later.once("containers", after: .milliseconds(100)) { [weak self] in self?.publishContainers() }
            later.once("details", after: .milliseconds(150)) { [weak self] in self?.fetchDetails() }
        case "image":
            later.once("images", after: .milliseconds(400)) { [weak self] in await self?.loadImages() }
        case "volume":
            later.once("volumes", after: .milliseconds(400)) { [weak self] in await self?.loadVolumes() }
        case "network":
            later.once("networks", after: .milliseconds(400)) { [weak self] in await self?.loadNetworks() }
        default:
            break
        }
    }

    private func loadContainers() async {
        let generation = generation
        do {
            let list = try await docker.get([DockerRecords.ContainerSummary].self, "/containers/json?all=1")
            guard generation == self.generation else { return }
            hasListedContainers = true
            book.replace(with: list.map(DockerReading.container))
            publishContainers()
            fetchDetails()
        } catch {
            if generation == self.generation, containers.value == nil { containers = .failed("\(error)") }
        }
    }

    private func loadImages() async {
        let generation = generation
        do {
            let records = try await docker.get([DockerRecords.ImageSummary].self, "/images/json")
            guard generation == self.generation else { return }
            imageRecords = records
            publishResources()
            await learnArchitectures()
        } catch {
            if generation == self.generation, images.value == nil { images = .failed("\(error)") }
        }
    }

    private func loadVolumes() async {
        let generation = generation
        do {
            let records = try await docker.get(DockerRecords.VolumeList.self, "/volumes").Volumes ?? []
            guard generation == self.generation else { return }
            volumeRecords = records
            publishResources()
            later.once("volume sizes", after: .zero) { [weak self] in await self?.measureVolumes() }
        } catch {
            if generation == self.generation, volumes.value == nil { volumes = .failed("\(error)") }
        }
    }

    // Docker walks every volume for this, which takes seconds on a big engine; the list never waits for it.
    private func measureVolumes() async {
        let generation = generation
        guard let usage = try? await docker.get(DockerRecords.DiskUsage.self, "/system/df?type=volume"), generation == self.generation else { return }
        volumeSizes = Dictionary((usage.Volumes ?? []).compactMap { volume in volume.UsageData?.Size.map { (volume.Name, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        publishResources()
    }

    private func loadNetworks() async {
        let generation = generation
        do {
            let records = try await docker.get([DockerRecords.NetworkSummary].self, "/networks")
            guard generation == self.generation else { return }
            networkRecords = records
            publishResources()
        } catch {
            if generation == self.generation, networks.value == nil { networks = .failed("\(error)") }
        }
    }

    private func fetchDetails() {
        guard !isFetchingDetails else { return }
        isFetchingDetails = true
        let generation = generation
        Task {
            defer { isFetchingDetails = false }
            while generation == self.generation, case let ids = book.takeNeedingDetails(), !ids.isEmpty {
                await withTaskGroup(of: (Container.ID, Container??).self) { group in
                    var queued = ids.makeIterator()
                    func next() {
                        guard let id = queued.next() else { return }
                        group.addTask { [docker] in (id, await Self.details(of: id, docker: docker)) }
                    }
                    for _ in 0..<8 { next() }
                    for await (id, fetched) in group {
                        if let fetched, generation == self.generation { book.update(id, with: fetched) }
                        next()
                    }
                }
                publishContainers()
            }
            await learnArchitectures()
        }
    }

    // nil when the container is gone, nil inside when the engine could not say.
    private nonisolated static func details(of id: Container.ID, docker: Docker) async -> Container?? {
        do {
            return .some(DockerReading.container(try await docker.get(DockerRecords.ContainerDetails.self, "/containers/\(id)/json")))
        } catch let error as DockerError where error.status == 404 {
            return .some(nil)
        } catch {
            return nil
        }
    }

    private func learnArchitectures() async {
        let wanted = Set((imageRecords ?? []).map(\.Id) + book.byID.values.map(\.imageID)).subtracting(architecturesAsked).filter { !$0.isEmpty }
        guard !wanted.isEmpty else { return }
        architecturesAsked.formUnion(wanted)
        await withTaskGroup(of: (String, String?).self) { group in
            var queued = wanted.makeIterator()
            func next() {
                guard let id = queued.next() else { return }
                group.addTask { [docker] in (id, try? await docker.get(DockerRecords.ImageDetails.self, "/images/\(id)/json").Architecture) }
            }
            for _ in 0..<6 { next() }
            for await (id, architecture) in group {
                if let architecture { architectures[id] = architecture }
                next()
            }
        }
        publishContainers()
    }

    private func publishContainers() {
        guard hasListedContainers else { return }
        let list = book.containers.map { facts.dressed($0, architecture: architectures[$0.imageID]) }
        if containers.value != list { containers = .loaded(list) }
        containersChanged(list)
        later.once("resources", after: .milliseconds(300)) { [weak self] in self?.publishResources() }
    }

    private func publishResources() {
        let list = containers.value ?? []
        if let imageRecords {
            let users = Dictionary(grouping: list, by: \.imageID).mapValues { $0.map(\.name) }
            let shown = imageRecords.map { DockerReading.image($0, architecture: architectures[$0.Id], usedBy: users[$0.Id] ?? []) }
            if images.value != shown { images = .loaded(shown) }
        }
        if let volumeRecords {
            var users: [String: [String]] = [:]
            for container in list {
                for mount in container.mounts where mount.kind == .volume { users[mount.source, default: []].append(container.name) }
            }
            let shown = volumeRecords.sorted { $0.Name < $1.Name }.map {
                DockerReading.volume($0, size: volumeSizes?[$0.Name], usedBy: users[$0.Name] ?? [])
            }
            if volumes.value != shown { volumes = .loaded(shown) }
        }
        if let networkRecords {
            var users: [String: [String]] = [:]
            for container in list {
                for network in container.networks { users[network, default: []].append(container.name) }
            }
            let shown = networkRecords.sorted { ($0.Name.isBuiltInNetwork ? 0 : 1, $0.Name) < ($1.Name.isBuiltInNetwork ? 0 : 1, $1.Name) }
                .map { DockerReading.network($0, usedBy: users[$0.Name] ?? []) }
            if networks.value != shown { networks = .loaded(shown) }
        }
    }

}

private extension String {
    var isBuiltInNetwork: Bool { ["bridge", "host", "none"].contains(self) }
}

// Splits a streamed body into newline separated JSON documents.
nonisolated struct JSONLines {
    private var pending: [UInt8] = []

    mutating func feed(_ bytes: [UInt8]) -> [Data] {
        pending += bytes
        var lines: [Data] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: UInt8(ascii: "\n")) {
            if newline > start { lines.append(Data(pending[start..<newline])) }
            start = newline + 1
        }
        pending.removeFirst(start)
        return lines
    }
}
