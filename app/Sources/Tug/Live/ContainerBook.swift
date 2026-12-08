import Foundation

// The container list kept in step with Docker's events. Events give the state at once; a details fetch
// fills in the rest, and a container whose fetch comes back after it was destroyed stays gone.
nonisolated struct ContainerBook {
    private(set) var byID: [Container.ID: Container] = [:]
    private(set) var needingDetails: Set<Container.ID> = []
    private var destroyed: Set<Container.ID> = []

    var containers: [Container] {
        byID.values.sorted { first, second in
            switch first.name.localizedStandardCompare(second.name) {
            case .orderedSame: first.id < second.id
            case let order: order == .orderedAscending
            }
        }
    }

    mutating func replace(with list: [Container]) {
        byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        needingDetails = Set(byID.keys)
        destroyed = []
    }

    mutating func apply(_ event: ContainerEvent) {
        let id = event.id
        guard !destroyed.contains(id) else { return }
        switch event.action {
        case "destroy":
            byID[id] = nil
            needingDetails.remove(id)
            destroyed.insert(id)
            return
        case "create":
            if byID[id] == nil { byID[id] = Self.placeholder(for: event) }
        case "start", "unpause":
            byID[id]?.state = .running
        case "die":
            byID[id]?.state = .exited(code: event.attributes["exitCode"].flatMap(Int.init) ?? 0)
        case "pause":
            byID[id]?.state = .paused
        case "rename":
            if let name = event.attributes["name"] { byID[id]?.name = name }
        case "update":
            break
        default:
            return
        }
        needingDetails.insert(id)
    }

    // Marks the change the user asked for until Docker's events confirm it.
    mutating func expect(_ state: ContainerState, for id: Container.ID) {
        byID[id]?.state = state
    }

    mutating func takeNeedingDetails() -> Set<Container.ID> {
        defer { needingDetails = [] }
        return needingDetails
    }

    mutating func update(_ id: Container.ID, with fetched: Container?) {
        guard let fetched else {
            byID[id] = nil
            return
        }
        guard !destroyed.contains(id) else { return }
        byID[id] = fetched
    }

    mutating func needDetails(of id: Container.ID) {
        needingDetails.insert(id)
    }

    private static func placeholder(for event: ContainerEvent) -> Container {
        let labels = event.attributes.filter { !["name", "image", "exitCode", "signal", "execDuration"].contains($0.key) }
        return Container(id: event.id, name: event.attributes["name"] ?? String(event.id.prefix(12)), image: event.attributes["image"] ?? "",
                         project: labels[DockerReading.projectLabel], state: .exited(code: 0), ports: [],
                         clock: .followsMac, platform: .arm64, command: "", mounts: [], environment: [], labels: labels,
                         memoryLimit: 0, created: .now)
    }
}

nonisolated struct ContainerEvent: Sendable, Equatable {
    var id: Container.ID
    var action: String
    var attributes: [String: String] = [:]
}
