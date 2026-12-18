import SwiftUI

struct MenuBarPanel: View {
    let engine: any Engine
    let navigation: Navigation
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Hairline()
            if engine.state.isUp, let containers = engine.containers.value {
                running(containers)
            } else {
                Text(downNote)
                    .font(Theme.mono(11))
                    .foregroundStyle(Tone.muted)
                    .padding(14)
            }
            RunningDesktops(engine: engine, navigation: navigation)
            Hairline()
            VStack(spacing: 2) {
                MenuRow(title: "Open Tug", shortcut: "⌘O") { show(.containers) }
                    .keyboardShortcut("o")
                MenuRow(title: "Settings…", shortcut: "⌘,") { show(.settings) }
                MenuRow(title: "Quit Tug", shortcut: "⌘Q") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .padding(6)
        }
        .frame(width: 340)
        .background(Theme.background)
        .font(Theme.mono(12))
    }

    private var downNote: String {
        switch engine.state {
        case .starting: "Starting the engine…"
        case .connecting: "Connecting to the engine…"
        case .tooOld: "This engine is older than the app."
        case .notInstalled: "Tug is not installed."
        default: "No container runs while the engine is stopped."
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            StateDot(engine: engine.state)
            VStack(alignment: .leading, spacing: 2) {
                Text("Tug  \(engine.state.title.lowercased())").font(Theme.mono(12, .bold))
                if engine.state.isUp {
                    Text("CPU \(Format.percent(engine.machine.cpu))  MEM \(Format.bytes(engine.machine.memory)) of \(Format.bytes(engine.machine.memoryLimit))")
                        .font(Theme.mono(10))
                        .foregroundStyle(Tone.muted)
                        .monospacedDigit()
                }
            }
            Spacer()
            Button(engine.state.isUp ? "Stop" : "Start") { engine.state.isUp ? engine.stop() : engine.start() }
                .buttonStyle(FlatButtonStyle(kind: engine.state.isUp ? .plain : .primary))
                .disabled(!engine.state.canPower)
        }
        .padding(14)
    }

    private func running(_ containers: [Container]) -> some View {
        let groups = Dictionary(grouping: containers, by: { $0.project ?? "" })
        let names = groups.keys.sorted { ($0.isEmpty ? 1 : 0, $0) < ($1.isEmpty ? 1 : 0, $1) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(names, id: \.self) { name in
                    ProjectBlock(name: name, containers: groups[name] ?? [], engine: engine)
                }
            }
            .padding(.vertical, 10)
        }
        .frame(maxHeight: 440)
        .fixedSize(horizontal: false, vertical: containers.count < 14)
    }

    private func show(_ pane: Pane) {
        navigation.pane = pane
        openWindow(id: "main")
        NSApp.activate()
    }
}

private struct ProjectBlock: View {
    let name: String
    let containers: [Container]
    let engine: any Engine

    var body: some View {
        let shown = containers.filter { !$0.state.canStart }
        let sharedClock = name.isEmpty ? nil : ProjectGroup(name: name, containers: containers).sharedClock
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Caption(name.isEmpty ? "Other containers" : name)
                Text("\(shown.count)/\(containers.count)").font(Theme.mono(10)).foregroundStyle(Tone.faint)
                Spacer()
                if !name.isEmpty { ClockMenu(project: name, clock: sharedClock, engine: engine) }
                if containers.contains(where: \.state.canStart) {
                    SmallButton(title: "Start all \(name)", symbol: "play.fill") { engine.perform(.start, on: containers.map(\.id)) }
                } else {
                    SmallButton(title: "Stop all \(name)", symbol: "stop.fill") { engine.perform(.stop, on: containers.map(\.id)) }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 24)
            ForEach(shown) { container in
                HStack(spacing: 8) {
                    StateDot(container: container.state)
                    Text(container.shortName).lineLimit(1).truncationMode(.middle)
                    if container.clock.isShifted && container.clock != sharedClock { Tag(text: ClockWords.short(container.clock.offset), isAccent: true) }
                    Spacer()
                    Text(verbatim: container.ports.first.map { String($0.host) } ?? "").font(Theme.mono(11)).foregroundStyle(Tone.faint)
                    SmallButton(title: "Stop \(container.name)", symbol: "stop.fill") { engine.perform(.stop, on: [container.id]) }
                        .disabled(container.state.isBusy)
                }
                .padding(.horizontal, 14)
                .frame(height: 24)
            }
        }
    }
}

// VMs run on their own, so they show whatever the engine is doing; machines need it up.
private struct RunningDesktops: View {
    let engine: any Engine
    let navigation: Navigation

    var body: some View {
        let vms = engine.virtualMachines.filter { $0.state == .running }
        let machines = engine.machines.filter { $0.state == .running }
        if !vms.isEmpty || !machines.isEmpty {
            Hairline()
            VStack(alignment: .leading, spacing: 10) {
                if !vms.isEmpty {
                    block("VMs", count: vms.count) {
                        ForEach(vms) { vm in
                            row(vm.name, dot: StateDot(vm: vm.state), detail: "\(vm.cpus) CPUs  \(Format.bytes(Int64(vm.memoryMiB) << 20))") {
                                SmallButton(title: "Show \(vm.name)", symbol: "macwindow") { engine.perform(.open, on: vm.id) }
                                SmallButton(title: "Suspend \(vm.name)", symbol: "pause.fill") { engine.perform(.suspend, on: vm.id) }
                            }
                        }
                    }
                }
                if !machines.isEmpty {
                    block("Machines", count: machines.count) {
                        ForEach(machines) { machine in
                            row(machine.name, dot: StateDot(machine: machine.state), detail: machine.memory.map(Format.bytes) ?? "") {
                                if machine.clock.isShifted { Tag(text: ClockWords.short(machine.clock.offset), isAccent: true) }
                                SmallButton(title: "Open a shell in \(machine.name)", symbol: "apple.terminal") {
                                    MachineCommands(engine: engine, navigation: navigation, askToDelete: { _ in }).openShell(machine)
                                }
                                SmallButton(title: "Stop \(machine.name)", symbol: "stop.fill") { engine.perform(MachineAction.stop, on: machine.id) }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 10)
        }
    }

    private func block<Rows: View>(_ title: String, count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Caption(title)
                Text(String(count)).font(Theme.mono(10)).foregroundStyle(Tone.faint)
            }
            .padding(.horizontal, 14)
            .frame(height: 24)
            rows()
        }
    }

    private func row<Actions: View>(_ name: String, dot: StateDot, detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            dot
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(detail).font(Theme.mono(11)).foregroundStyle(Tone.faint).monospacedDigit()
            actions()
        }
        .padding(.horizontal, 14)
        .frame(height: 24)
    }
}

private struct ClockMenu: View {
    let project: String
    let clock: ContainerClock?
    let engine: any Engine

    var body: some View {
        Menu {
            Section("Clock of \(project)") {
                ForEach([-30 * 86_400, -86_400, -3_600, 3_600, 86_400, 30 * 86_400] as [TimeInterval], id: \.self) { offset in
                    Button(ClockWords.offset(offset)) { engine.setClock(offset, for: .project(project)) }
                }
            }
            Divider()
            Button("Follow the Mac") { engine.setClock(nil, for: .project(project)) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "clock").font(.system(size: 10, weight: .semibold))
                if let clock, clock.isShifted { Text(ClockWords.short(clock.offset)) } else if clock == nil { Text("mixed") }
            }
            .font(Theme.mono(10, .bold))
            .foregroundStyle(clock?.isShifted == false ? Theme.muted : Theme.accent)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Move the clock of \(project)")
        .accessibilityLabel("Clock of \(project)")
    }
}

private struct SmallButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(isHovered ? Theme.text : Theme.muted)
                .frame(width: 20, height: 20)
                .background(isHovered ? Theme.hover : .clear, in: .rect(cornerRadius: 4))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct MenuRow: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(isHovered ? Theme.onAccent : Theme.faint)
            }
            .foregroundStyle(isHovered ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(isHovered ? Theme.accent : .clear, in: .rect(cornerRadius: 4))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
