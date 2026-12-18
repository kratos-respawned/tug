import SwiftUI

struct MachineDetail: View {
    let machine: Machine
    let engine: any Engine
    let commands: MachineCommands

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            Group {
                if machine.state == .running && engine.state.isUp {
                    ClockPanel(target: .machine(machine.id), clock: machine.clock, engine: engine,
                               note: "A restart puts \(machine.name) back on the clock it was created with.", subject: "Machine")
                } else {
                    Text(stoppedNote)
                        .font(Theme.mono(11))
                        .foregroundStyle(Tone.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .id(machine.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var stoppedNote: String {
        let clock = machine.clock.isShifted ? ClockWords.offset(machine.clock.offset).lowercased() : "on the Mac's clock"
        return machine.state.isBusy ? "\(machine.state.title)…" : "Start \(machine.name) to move its clock. It starts \(clock)."
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StateDot(machine: machine.state)
            Text(machine.name)
                .font(Theme.mono(14, .bold))
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(machine.state.title.lowercased())
                .font(Theme.mono(11))
                .foregroundStyle(Theme.muted)
                .fixedSize()
            Text(machine.image + "  /  " + machine.arch)
                .font(Theme.mono(11))
                .foregroundStyle(Tone.faint)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.leading, 6)
            Spacer(minLength: 16)
            actions.fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if machine.state == .running || machine.state == .stopping {
                Button("Stop") { engine.perform(MachineAction.stop, on: machine.id) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(machine.state.isBusy)
            } else {
                Button("Start") { engine.perform(MachineAction.start, on: machine.id) }
                    .buttonStyle(FlatButtonStyle(kind: .primary))
                    .disabled(machine.state.isBusy)
                    .help(engine.state.isUp ? "Start \(machine.name)" : "Start the engine, then \(machine.name)")
            }
            IconButton("Open Shell", symbol: "apple.terminal") { commands.openShell(machine) }
                .disabled(machine.state.isBusy)
            IconButton("Delete", symbol: "trash") { commands.askToDelete(machine) }
                .disabled(machine.state.isBusy)
        }
    }
}
