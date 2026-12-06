import SwiftUI

struct ContainerTable: View {
    let rows: [ContainerRow]
    let usage: [Container.ID: Usage]
    @Binding var selection: Set<String>
    @Binding var collapsed: Set<String>
    let commands: ContainerCommands
    let containersFor: (Set<String>) -> [Container]

    var body: some View {
        Table(of: ContainerRow.self, selection: $selection) {
            TableColumn("Name") { row in NameCell(row: row) }
                .width(min: 200, ideal: 300)
            TableColumn("Image") { row in
                if case .container(let container) = row {
                    Text(container.image).foregroundStyle(Theme.muted).help(container.image)
                }
            }
            .width(min: 120, ideal: 210)
            TableColumn("Ports") { row in
                if case .container(let container) = row { PortsCell(container: container, commands: commands) }
            }
            .width(min: 70, ideal: 120)
            TableColumn("CPU") { row in UsageCell(text: cpu(for: row)) }
                .width(min: 52, ideal: 60, max: 80)
                .alignment(.trailing)
            TableColumn("Memory") { row in UsageCell(text: memory(for: row)) }
                .width(min: 64, ideal: 76, max: 100)
                .alignment(.trailing)
            TableColumn("Clock") { row in ClockCell(row: row) }
                .width(min: 64, ideal: 90, max: 140)
        } rows: {
            ForEach(rows) { row in
                switch row {
                case .project(let group):
                    DisclosureTableRow(row, isExpanded: expanded(group.id)) {
                        ForEach(group.containers) { TableRow(ContainerRow.container($0)) }
                    }
                case .container:
                    TableRow(row)
                }
            }
        }
        .font(Theme.mono(12))
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .contextMenu(forSelectionType: String.self) { ids in
            let containers = containersFor(ids)
            if !containers.isEmpty { ContainerMenu(containers: containers, commands: commands) }
        }
        .onDeleteCommand {
            let containers = containersFor(selection)
            if !containers.isEmpty { commands.run(.remove, containers) }
        }
    }

    private func expanded(_ id: String) -> Binding<Bool> {
        Binding(get: { !collapsed.contains(id) },
                set: { isOpen in if isOpen { collapsed.remove(id) } else { collapsed.insert(id) } })
    }

    private func cpu(for row: ContainerRow) -> String {
        let values = containers(in: row).compactMap { usage[$0.id]?.cpu }
        return values.isEmpty ? "" : Format.percent(values.reduce(0, +))
    }

    private func memory(for row: ContainerRow) -> String {
        let values = containers(in: row).compactMap { usage[$0.id]?.memory }
        return values.isEmpty ? "" : Format.bytes(values.reduce(0, +))
    }

    private func containers(in row: ContainerRow) -> [Container] {
        switch row {
        case .project(let group): group.containers
        case .container(let container): [container]
        }
    }
}

private struct NameCell: View {
    let row: ContainerRow

    var body: some View {
        switch row {
        case .project(let group):
            HStack(spacing: 8) {
                Text(group.name).font(Theme.mono(12, .bold))
                Text("\(group.running)/\(group.containers.count)")
                    .foregroundStyle(Theme.faint)
                    .help("\(group.running) of \(group.containers.count) running")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Project \(group.name), \(group.running) of \(group.containers.count) running")
        case .container(let container):
            HStack(spacing: 8) {
                StateDot(container: container.state)
                Text(container.name)
                    .foregroundStyle(container.state.canStart ? Theme.muted : Theme.text)
                    .truncationMode(.middle)
                if container.state.isBusy {
                    Text(container.state.title.lowercased()).foregroundStyle(Theme.faint)
                } else if case .exited(let code) = container.state, code != 0 {
                    Text("exited \(code)").foregroundStyle(Theme.faint)
                }
                if case .x86(let running, _) = container.platform {
                    Tag(text: "x86 · \(running.title)")
                        .help("An amd64 image, translated by \(running.title)")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(container.name), \(container.state.title)")
        }
    }
}

private struct PortsCell: View {
    let container: Container
    let commands: ContainerCommands

    var body: some View {
        HStack(spacing: 6) {
            ForEach(container.ports, id: \.self) { port in
                PortLink(port: port) { commands.open(port, of: container) }
            }
        }
    }
}

private struct PortLink: View {
    let port: PublishedPort
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            Text(port.title)
                .underline(true, pattern: isHovered ? .solid : .dot, color: isHovered ? Theme.accent : Theme.faint)
                .foregroundStyle(isHovered ? Theme.accent : Theme.text)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointerStyle(.link)
        .help(port.isWeb ? "Open \(port.link.absoluteString)" : "Copy localhost:\(port.host)")
        .accessibilityLabel(Text(verbatim: port.isWeb ? "Open port \(port.host) in browser" : "Copy port \(port.host)"))
    }
}

private struct UsageCell: View {
    let text: String

    var body: some View {
        Text(text).monospacedDigit().foregroundStyle(Theme.muted)
    }
}

private struct ClockCell: View {
    let row: ContainerRow

    var body: some View {
        switch row {
        case .project(let group):
            if let clock = group.sharedClock { badge(clock) }
            else if group.containers.contains(where: \.clock.isShifted) { Tag(text: "mixed", isAccent: true) }
        case .container(let container):
            badge(container.clock)
        }
    }

    @ViewBuilder
    private func badge(_ clock: ContainerClock) -> some View {
        switch clock {
        case .shifted(let offset):
            Tag(text: ClockWords.short(offset), isAccent: true)
                .help("Clock \(ClockWords.offset(offset).lowercased())")
                .accessibilityLabel("Clock \(ClockWords.offset(offset))")
        case .cannotShift:
            Text("fixed").foregroundStyle(Theme.faint).help("tug.clock=none: follows the Mac, cannot be shifted")
        case .followsMac:
            EmptyView()
        }
    }
}
