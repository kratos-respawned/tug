import SwiftUI

struct EngineStatus: View {
    let engine: any Engine

    var body: some View {
        let machine = engine.machine
        let isMeasured = engine.state.isUp && machine.memory > 0
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StateDot(engine: engine.state)
                Text(engine.state.title)
                    .font(Theme.mono(12, .bold))
                    .foregroundStyle(Tone.text)
                Spacer()
                PowerButton(state: engine.state, start: engine.start, stop: engine.stop)
            }
            .accessibilityElement(children: .contain)
            Reading(label: "CPU", value: isMeasured ? Format.percent(machine.cpu) : "–",
                    detail: "\(machine.cpuCount) cores", fraction: machine.cpu / 100)
            Reading(label: "MEM", value: isMeasured ? Format.bytes(machine.memory) : "–",
                    detail: "of \(Format.bytes(machine.memoryLimit))",
                    fraction: Double(machine.memory) / Double(max(machine.memoryLimit, 1)))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}

private struct Reading: View {
    let label: String
    let value: String
    let detail: String
    let fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Caption(label).frame(width: 30, alignment: .leading)
                Text(value).font(Theme.mono(11)).foregroundStyle(Tone.text).monospacedDigit()
                Spacer()
                Text(detail).font(Theme.mono(10)).foregroundStyle(Tone.faint)
            }
            Meter(fraction: fraction)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label == "MEM" ? "Memory" : label) \(value) \(detail)")
    }
}

private struct PowerButton: View {
    let state: EngineState
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        let isUp = state.isUp
        Button(isUp ? "Stop" : "Start", action: isUp ? stop : start)
            .buttonStyle(FlatButtonStyle(kind: .quiet))
            .disabled(!state.canPower)
            .help(isUp ? "Stop the containers and the VM" : "Boot the VM now")
    }
}

struct StateDot: View {
    enum Look { case on, off, busy, alert }
    let look: Look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(engine state: EngineState) {
        look = switch state {
        case .running: .on
        case .starting, .stopping, .connecting: .busy
        case .idle, .stopped, .notInstalled, .tooOld: .off
        }
    }

    init(container state: ContainerState) {
        look = switch state {
        case .running: .on
        case .starting, .stopping: .busy
        case .restarting: .alert
        case .paused: .off
        case .exited(let code): code == 0 || code == 137 ? .off : .alert
        }
    }

    var body: some View {
        Group {
            switch look {
            case .on: Circle().fill(Tone.text)
            case .off: Circle().strokeBorder(Tone.faint, lineWidth: 1.5)
            case .busy: pulsing(Circle().fill(Tone.muted), lowest: 0.25)
            case .alert: pulsing(Circle().fill(Tone.accent), lowest: 0.35)
            }
        }
        .frame(width: 8, height: 8)
        // A pulsing dot is an AppKit view, whose baseline would otherwise sit at its top.
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func pulsing(_ dot: some View, lowest: Float) -> some View {
        if reduceMotion { dot } else { Pulse(lowest: lowest) { dot } }
    }
}
