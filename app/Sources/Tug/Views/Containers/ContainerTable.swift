import SwiftUI

struct ContainerTable: View {
    let rows: [ContainerRow]
    let usage: [Container.ID: Usage]
    @Binding var selection: Set<String>
    @Binding var collapsed: Set<String>
    let commands: ContainerCommands
    let containersFor: (Set<String>) -> [Container]
    let rowShown: (String, Bool) -> Void

    var body: some View {
        Table(of: ContainerRow.self, selection: $selection) {
            TableColumn("Name") { row in
                NameCell(row: row)
                    .onAppear { rowShown(row.id, true) }
                    .onDisappear { rowShown(row.id, false) }
            }
                .width(min: 170, ideal: 240)
            TableColumn("Image") { row in
                if case .container(let container) = row {
                    Text(container.image).foregroundStyle(Tone.muted).help(container.image)
                }
            }
            .width(min: 90, ideal: 160)
            TableColumn("Ports") { row in
                if case .container(let container) = row { PortsCell(container: container, commands: commands) }
            }
            .width(min: 70, ideal: 100)
            TableColumn("CPU") { row in UsageCell(text: cpu(for: row)) }
                .width(min: 52, ideal: 56, max: 80)
                .alignment(.trailing)
            TableColumn("Memory") { row in UsageCell(text: memory(for: row)) }
                .width(min: 64, ideal: 72, max: 100)
                .alignment(.trailing)
            TableColumn("Clock") { row in ClockCell(row: row) }
                .width(min: 88, ideal: 90)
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
                Text(group.name).font(Theme.mono(12, .bold)).truncationMode(.middle).help(group.name)
                Text("\(group.running)/\(group.containers.count)")
                    .foregroundStyle(Tone.faint)
                    .help("\(group.running) of \(group.containers.count) running")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Project \(group.name), \(group.running) of \(group.containers.count) running")
        case .container(let container):
            HStack(spacing: 8) {
                StateDot(container: container.state)
                Text(container.shortName)
                    .foregroundStyle(container.state.canStart ? Tone.muted : Tone.text)
                    .truncationMode(.middle)
                    .help(container.name)
                if container.state.isBusy {
                    Text(container.state.title.lowercased()).foregroundStyle(Tone.faint)
                } else if case .exited(let code) = container.state, code != 0 {
                    Text("exited \(code)").foregroundStyle(Tone.faint)
                }
                if case .x86(let running, let next) = container.platform {
                    Tag(text: running == next ? "x86 · \(running.title)" : "x86 · \(running.title) → \(next.title)")
                        .layoutPriority(1)
                        .help(running == next ? "An amd64 image, translated by \(running.title)"
                              : "Translated by \(running.title) now, by \(next.title) from the next start")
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
        let shown = container.ports.count > 3 ? Array(container.ports.prefix(2)) : container.ports
        HStack(spacing: 6) {
            ForEach(shown, id: \.self) { port in
                PortLink(port: port) { commands.open(port, of: container) }.fixedSize()
            }
            if shown.count < container.ports.count {
                Tag(text: "+\(container.ports.count - shown.count)")
                    .help(container.ports.map(\.mapping).joined(separator: "\n"))
                    .accessibilityLabel("\(container.ports.count - shown.count) more ports")
            }
        }
    }
}

private struct PortLink: View {
    let port: PublishedPort
    let open: () -> Void
    @State private var isHovered = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Button(action: open) {
            Text(port.title)
                .underline(true, pattern: isHovered ? .solid : .dot, color: prominence == .increased ? .white : isHovered ? Theme.accent : Theme.faint)
                .foregroundStyle(isHovered ? Tone.accent : Tone.text)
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
        Text(text).monospacedDigit().foregroundStyle(Tone.muted)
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
            Text("fixed").foregroundStyle(Tone.faint).help("tug.clock=none: follows the Mac, cannot be shifted")
        case .followsMac:
            EmptyView()
        }
    }
}
