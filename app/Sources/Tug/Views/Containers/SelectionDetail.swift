import SwiftUI

struct SelectionDetail: View {
    let selection: Set<String>
    let containers: [Container]
    let engine: any Engine
    let navigation: Navigation
    let commands: ContainerCommands
    @State private var tab = DetailTab.logs

    var body: some View {
        Group {
            if selection.count == 1, let id = selection.first, let container = containers.first(where: { $0.id == id }) {
                ContainerDetail(container: container, engine: engine, navigation: navigation, commands: commands, tab: $tab)
            } else if selection.count == 1, let id = selection.first,
                      let name = containers.compactMap(\.project).first(where: { ProjectGroup.id($0) == id }) {
                ProjectDetail(group: ProjectGroup(name: name, containers: containers.filter { $0.project == name }),
                              engine: engine, commands: commands)
            } else if selection.count > 1 {
                ManySelected(containers: ContainersPane.containers(in: selection, of: containers), commands: commands)
            } else {
                Text(engine.canListFiles ? "Select a container to see its logs, stats, files and clock." : "Select a container to see its logs, stats and clock.")
                    .font(Theme.mono(11))
                    .foregroundStyle(Tone.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.background)
    }
}

private struct ManySelected: View {
    let containers: [Container]
    let commands: ContainerCommands

    var body: some View {
        VStack(spacing: 14) {
            Text("\(containers.count) containers selected").font(Theme.mono(13, .bold))
            Text(containers.prefix(6).map(\.name).joined(separator: "  /  ") + (containers.count > 6 ? "  /  …" : ""))
                .font(Theme.mono(11))
                .foregroundStyle(Tone.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
            HStack(spacing: 8) {
                Button("Start") { commands.run(.start, containers) }
                    .disabled(!containers.contains(where: \.state.canStart))
                Button("Stop") { commands.run(.stop, containers) }
                    .disabled(!containers.contains(where: { !$0.state.canStart }))
                Button("Restart") { commands.run(.restart, containers) }
                Button("Remove…") { commands.run(.remove, containers) }
            }
            .buttonStyle(FlatButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
