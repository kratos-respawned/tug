import SwiftUI

struct ContainersPane: View {
    let engine: any Engine
    let navigation: Navigation
    @State private var search = ""
    @State private var collapsed: Set<String> = []
    @State private var removing: [Container] = []

    var body: some View {
        content
            .searchable(text: $search, placement: .toolbar, prompt: "Filter containers")
            .navigationTitle("Containers")
            .navigationSubtitle(subtitle)
            .confirmationDialog(removeTitle, isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
                Button(removing.contains(where: { !$0.state.canStart }) ? "Stop and Remove" : "Remove", role: .destructive) {
                    engine.perform(.remove, on: removing.map(\.id))
                    navigation.containerSelection.subtract(removing.map(\.id))
                    removing = []
                }
            } message: {
                Text("Volumes stay. Anonymous volumes of these containers are kept until you prune them.")
            }
    }

    @ViewBuilder
    private var content: some View {
        if engine.state.isUp {
            LoadableView(loadable: engine.containers, isEmpty: \.isEmpty, emptyTitle: "No containers yet",
                         emptyDetail: "Containers you start with docker run or docker compose up show here, grouped by project.",
                         retry: engine.reload) { containers in
                VSplitView {
                    ContainerTable(rows: ContainerRow.rows(from: containers, matching: search), usage: engine.usage,
                                   selection: Binding(get: { navigation.containerSelection }, set: { navigation.containerSelection = $0 }),
                                   collapsed: $collapsed, commands: commands,
                                   containersFor: { ids in Self.containers(in: ids, of: containers) })
                        .frame(minHeight: 140, idealHeight: 250)
                    SelectionDetail(selection: navigation.containerSelection, containers: containers, engine: engine,
                                    navigation: navigation, commands: commands)
                        .overlay(alignment: .top) { Hairline() }
                        .frame(minHeight: 280, idealHeight: 520)
                }
            }
        } else {
            EngineDown(state: engine.state, start: engine.start)
        }
    }

    private var commands: ContainerCommands {
        ContainerCommands(engine: engine, navigation: navigation, askToRemove: { removing = $0 })
    }

    private var subtitle: String {
        guard let containers = engine.containers.value, engine.state.isUp else { return "" }
        return "\(containers.filter(\.state.isRunning).count) running, \(containers.count) in all"
    }

    private var removeTitle: String {
        removing.count == 1 ? "Remove \(removing[0].name)?" : "Remove \(removing.count) containers?"
    }

    static func containers(in ids: Set<String>, of containers: [Container]) -> [Container] {
        let projects = Set(containers.compactMap(\.project).filter { ids.contains(ProjectGroup.id($0)) })
        return containers.filter { ids.contains($0.id) || $0.project.map(projects.contains) == true }
    }
}
