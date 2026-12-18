import SwiftUI

struct MachinesPane: View {
    let engine: any Engine
    let navigation: Navigation
    @State private var selection: Machine.ID?
    @State private var isCreating = false
    @State private var deleting: Machine?

    var body: some View {
        content
            .navigationTitle("Machines")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem {
                    Button("New Machine") { isCreating = true }
                        .buttonStyle(FlatButtonStyle(kind: .primary))
                        .help("Make a Linux machine with systemd in Tug's VM")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .sheet(isPresented: $isCreating) {
                NewMachineSheet(engine: engine) { selection = $0 }
            }
            .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                presenting: deleting) { machine in
                Button("Delete", role: .destructive) { engine.perform(MachineAction.delete, on: machine.id) }
            } message: { machine in
                Text("Everything installed and stored in \(machine.name) is erased. Files under /Users belong to the Mac and stay.")
            }
    }

    @ViewBuilder
    private var content: some View {
        let machines = engine.machines
        if machines.isEmpty {
            StateMessage(title: "No machines",
                         detail: "A machine is a Linux distro with systemd that keeps what you install, sharing Tug's VM with your containers. It is ready in under a minute.") {
                Button("New Machine") { isCreating = true }.buttonStyle(FlatButtonStyle(kind: .primary))
            }
        } else {
            SplitStack {
                MachineTable(machines: machines, selection: $selection, commands: commands)
            } bottom: {
                Group {
                    if let machine = machines.first(where: { $0.id == selection }) {
                        MachineDetail(machine: machine, engine: engine, commands: commands)
                    } else {
                        Text("Select a machine to start it, open a shell in it or move its clock.")
                            .font(Theme.mono(11))
                            .foregroundStyle(Tone.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Theme.background)
            }
        }
    }

    private var commands: MachineCommands {
        MachineCommands(engine: engine, navigation: navigation) { deleting = $0 }
    }

    private var subtitle: String {
        let machines = engine.machines
        guard !machines.isEmpty else { return "" }
        guard engine.state.isUp else { return "\(Format.count(machines.count, "machine")), stopped with the engine" }
        return "\(machines.filter { $0.state == .running }.count) running, \(machines.count) in all"
    }
}

private struct MachineTable: View {
    let machines: [Machine]
    @Binding var selection: Machine.ID?
    let commands: MachineCommands

    var body: some View {
        Table(machines, selection: $selection) {
            TableColumn("Name") { machine in
                HStack(spacing: 8) {
                    StateDot(machine: machine.state)
                    Text(machine.name)
                        .foregroundStyle(machine.state == .running ? Tone.text : Tone.muted)
                        .truncationMode(.middle)
                        .help(machine.name)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(machine.name), \(machine.state.title)")
            }
            .width(min: 140, ideal: 200)
            TableColumn("State") { machine in Text(machine.state.title.lowercased()).foregroundStyle(Tone.muted) }
                .width(min: 70, ideal: 90)
            TableColumn("Image") { machine in Text(machine.image).foregroundStyle(Tone.muted).help(machine.image) }
                .width(min: 90, ideal: 130)
            TableColumn("Arch") { machine in
                if machine.arch == "arm64" { Text("arm64").foregroundStyle(Tone.muted) } else { Tag(text: "x86 · amd64") }
            }
            .width(min: 60, ideal: 90)
            TableColumn("Clock") { machine in
                if machine.clock.isShifted {
                    Tag(text: ClockWords.short(machine.clock.offset), isAccent: true)
                        .help("Clock \(ClockWords.offset(machine.clock.offset).lowercased())")
                        .accessibilityLabel("Clock \(ClockWords.offset(machine.clock.offset))")
                }
            }
            .width(min: 70, ideal: 90)
            TableColumn("Memory") { machine in
                Text(machine.memory.map(Format.bytes) ?? "").foregroundStyle(Tone.muted).monospacedDigit()
            }
            .width(min: 60, ideal: 80, max: 110)
            .alignment(.trailing)
        }
        .resourceTableStyle()
        .contextMenu(forSelectionType: Machine.ID.self) { ids in
            if let machine = machines.first(where: { ids.contains($0.id) }) { MachineMenu(machine: machine, commands: commands) }
        } primaryAction: { ids in
            if let machine = machines.first(where: { ids.contains($0.id) }), !machine.state.isBusy { commands.openShell(machine) }
        }
        .onDeleteCommand {
            if let machine = machines.first(where: { $0.id == selection }), !machine.state.isBusy { commands.askToDelete(machine) }
        }
    }
}

private struct MachineMenu: View {
    let machine: Machine
    let commands: MachineCommands

    var body: some View {
        if machine.state == .running {
            Button("Stop") { commands.engine.perform(MachineAction.stop, on: machine.id) }
        } else {
            Button("Start") { commands.engine.perform(MachineAction.start, on: machine.id) }.disabled(machine.state.isBusy)
        }
        Button("Open Shell") { commands.openShell(machine) }.disabled(machine.state.isBusy)
        Divider()
        Button("Delete…", role: .destructive) { commands.askToDelete(machine) }.disabled(machine.state.isBusy)
    }
}

struct MachineCommands {
    let engine: any Engine
    let navigation: Navigation
    let askToDelete: (Machine) -> Void

    // tug machine shell starts the machine, and the engine, when they are stopped.
    func openShell(_ machine: Machine) {
        guard !engine.isDemo else { return navigation.show("Demo: a shell in \(machine.name) opens in Terminal here") }
        do {
            try Terminal.openShell(in: machine)
        } catch {
            navigation.show("Could not open a terminal: \(error.localizedDescription)")
        }
    }
}

extension StateDot {
    init(machine state: MachineStatus) {
        look = switch state {
        case .running: .on
        case .stopped: .off
        case .creating, .starting, .stopping, .deleting: .busy
        }
    }
}
