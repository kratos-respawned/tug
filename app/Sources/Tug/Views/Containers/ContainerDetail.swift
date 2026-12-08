import SwiftUI

enum DetailTab: String, CaseIterable, Identifiable {
    case logs, details, stats, files, clock
    var id: Self { self }
}

struct ContainerDetail: View {
    let container: Container
    let engine: any Engine
    let navigation: Navigation
    let commands: ContainerCommands
    @Binding var tab: DetailTab

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            Group {
                switch tab {
                case .logs: LogsTab(container: container, engine: engine, findRequests: navigation.findRequests)
                case .details: DetailsTab(container: container, engine: engine)
                case .stats: StatsTab(container: container, engine: engine)
                case .files: FilesTab(container: container, engine: engine)
                case .clock: ClockPanel(target: .container(container.id), clock: container.clock, engine: engine,
                                        note: "A restart puts \(container.name) back on the Mac's clock.")
                }
            }
            .id(container.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: navigation.findRequests) { tab = .logs }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StateDot(container: container.state)
                Text(container.name)
                    .font(Theme.mono(14, .bold))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(container.state.title.lowercased())
                    .font(Theme.mono(11))
                    .foregroundStyle(container.state == .restarting ? Theme.accent : Theme.muted)
                    .fixedSize()
                Spacer(minLength: 16)
                actions.fixedSize()
            }
            HStack(alignment: .bottom, spacing: 0) {
                TabStrip(selection: $tab, tabs: DetailTab.allCases.filter { $0 != .files || engine.canListFiles },
                         clockBadge: container.clock.isShifted ? ClockWords.short(container.clock.offset) : nil)
                    .fixedSize()
                Spacer(minLength: 16)
                Text(container.image + "  /  " + container.shortID)
                    .font(Theme.mono(11))
                    .foregroundStyle(Tone.faint)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if container.state.canStart {
                Button("Start") { commands.run(.start, [container]) }.buttonStyle(FlatButtonStyle(kind: .primary))
            } else {
                Button("Stop") { commands.run(.stop, [container]) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(container.state == .stopping)
            }
            IconButton("Restart", symbol: "arrow.clockwise") { commands.run(.restart, [container]) }
                .disabled(container.state.isBusy && container.state != .restarting)
            IconButton("Open Terminal", symbol: "apple.terminal") { commands.openTerminal(container) }
                .disabled(!container.state.isRunning)
            if let port = container.webPort {
                IconButton("Open localhost:\(port.host) in Browser", symbol: "safari") { commands.open(port, of: container) }
            }
            IconButton("Copy ID", symbol: "doc.on.doc") { commands.copyID(container) }
            IconButton("Remove", symbol: "trash") { commands.run(.remove, [container]) }
        }
    }
}

struct TabStrip: View {
    @Binding var selection: DetailTab
    var tabs = DetailTab.allCases
    var clockBadge: String?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                Button { selection = tab } label: {
                    HStack(spacing: 6) {
                        Text(tab.rawValue)
                        if tab == .clock, let clockBadge {
                            Text(clockBadge).textCase(nil).foregroundStyle(selection == tab ? Theme.onAccent : Theme.accent)
                        }
                    }
                }
                .buttonStyle(TabButtonStyle(isSelected: selection == tab))
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
    }
}

private struct TabButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        TabLabel(label: configuration.label, isSelected: isSelected)
    }
}

private struct TabLabel<Label: View>: View {
    let label: Label
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        label
            .font(Theme.mono(11, .bold))
            .textCase(.uppercase)
            .kerning(0.8)
            .foregroundStyle(isSelected ? Theme.onAccent : isHovered ? Theme.text : Theme.muted)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(isSelected ? Theme.accent : isHovered ? Theme.hover : .clear, in: .rect(cornerRadius: 4))
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}
