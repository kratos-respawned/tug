import SwiftUI

struct ProjectDetail: View {
    let group: ProjectGroup
    let engine: any Engine
    let commands: ContainerCommands

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(group.name).font(Theme.mono(14, .bold)).textSelection(.enabled)
                Text("compose project, \(group.running) of \(group.containers.count) running")
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 16)
                Button("Start All") { commands.run(.start, group.containers) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(!group.containers.contains(where: \.state.canStart))
                Button("Stop All") { commands.run(.stop, group.containers) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(group.running == 0)
                IconButton("Restart All", symbol: "arrow.clockwise") { commands.run(.restart, group.containers) }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Hairline()
            ClockPanel(target: .project(group.name), clock: group.sharedClock ?? .followsMac, engine: engine, note: note)
        }
    }

    private var note: String {
        let fixed = group.containers.filter { $0.clock == .cannotShift }.map(\.name)
        var lines = ["Moves every container of \(group.name) by the same amount at once, so they agree to the second."]
        if group.sharedClock == nil { lines.append("Its containers are on different clocks now; a move puts them on one.") }
        if !fixed.isEmpty { lines.append("\(fixed.joined(separator: ", ")) keeps the Mac's clock (tug.clock=none).") }
        return lines.joined(separator: " ")
    }
}
