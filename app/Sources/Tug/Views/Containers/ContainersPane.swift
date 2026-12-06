import SwiftUI

struct ContainersPane: View {
    let engine: any Engine
    let navigation: Navigation
    @State private var search = ""
    @State private var collapsed: Set<String> = []
    @State private var removing: [Container] = []
    @State private var rowsOnScreen = RowsOnScreen()

    var body: some View {
        content
            .searchable(text: $search, placement: .toolbar, prompt: "Filter containers")
            .navigationTitle("Containers")
            .navigationSubtitle(subtitle)
            .onChange(of: engine.containers.value?.count) { rowsOnScreen.mark(nil, shown: false, engine: engine) }
            .onDisappear { rowsOnScreen.clear(engine: engine) }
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
                SplitStack {
                    ContainerTable(rows: ContainerRow.rows(from: containers, matching: search), usage: engine.usage,
                                   selection: Binding(get: { navigation.containerSelection }, set: { navigation.containerSelection = $0 }),
                                   collapsed: $collapsed, commands: commands,
                                   containersFor: { ids in Self.containers(in: ids, of: containers) },
                                   rowShown: { id, isShown in rowsOnScreen.mark(id, shown: isShown, engine: engine) })
                } bottom: {
                    SelectionDetail(selection: navigation.containerSelection, containers: containers, engine: engine,
                                    navigation: navigation, commands: commands)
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

// Which rows the table has on screen, so only their containers are measured. Not observed: scrolling must not redraw the pane.
private final class RowsOnScreen {
    private var shown: Set<String> = []
    private var pending: Task<Void, Never>?

    func mark(_ row: String?, shown isShown: Bool, engine: any Engine) {
        if let row { if isShown { shown.insert(row) } else { shown.remove(row) } }
        pending?.cancel()
        pending = Task { [shown] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            engine.showUsage(of: Set(ContainersPane.containers(in: shown, of: engine.containers.value ?? []).map(\.id)))
        }
    }

    func clear(engine: any Engine) {
        pending?.cancel()
        shown = []
        engine.showUsage(of: [])
    }
}
