import Foundation

struct ProjectGroup: Hashable {
    let name: String
    var containers: [Container]

    var id: String { Self.id(name) }
    var running: Int { containers.filter(\.state.isRunning).count }

    var sharedClock: ContainerClock? {
        let clocks = Set(containers.map(\.clock).filter { $0 != .cannotShift })
        return clocks.count == 1 ? clocks.first : nil
    }

    static func id(_ name: String) -> String { "project:" + name }
}

enum ContainerRow: Identifiable, Hashable {
    case project(ProjectGroup)
    case container(Container)

    var id: String {
        switch self {
        case .project(let group): group.id
        case .container(let container): container.id
        }
    }

    static func rows(from containers: [Container], matching search: String) -> [ContainerRow] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? containers : containers.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.image.localizedCaseInsensitiveContains(query)
                || ($0.project?.localizedCaseInsensitiveContains(query) ?? false)
        }
        let projects = Dictionary(grouping: shown.filter { $0.project != nil }, by: { $0.project! })
            .map { ProjectGroup(name: $0.key, containers: $0.value) }
            .sorted { $0.name < $1.name }
        return projects.map(ContainerRow.project) + shown.filter { $0.project == nil }.map(ContainerRow.container)
    }
}

extension Container {
    var shortName: String {
        guard let project, name.hasPrefix(project + "-"), name.count > project.count + 1 else { return name }
        return String(name.dropFirst(project.count + 1))
    }
}
