import SwiftUI

struct ClockPanel: View {
    let target: ClockTarget
    let clock: ContainerClock
    let engine: any Engine
    let note: String
    var subject = "Container"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if clock == .cannotShift {
                    FixedClock()
                } else {
                    ClockFaces(subject: subject, offset: clock.offset)
                    ClockRuler(offset: clock.offset)
                    ClockControls(offset: clock.offset) { engine.setClock($0, for: target) }
                    Text(note)
                        .font(Theme.mono(11))
                        .foregroundStyle(Tone.faint)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ClockFaces: View {
    let subject: String
    let offset: TimeInterval

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .top, spacing: 0) {
                Face(caption: subject, time: context.date.addingTimeInterval(offset), isShifted: offset != 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 6) {
                    Text(ClockWords.offset(offset))
                        .font(Theme.mono(12, .bold))
                        .foregroundStyle(offset == 0 ? Theme.muted : Theme.accent)
                        .contentTransition(.numericText())
                    Image(systemName: offset < 0 ? "arrow.left" : offset > 0 ? "arrow.right" : "equal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Tone.faint)
                }
                .padding(.top, 26)
                .frame(minWidth: 200)
                Face(caption: "Mac", time: context.date, isShifted: false, isQuiet: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

private struct Face: View {
    private static let digits: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    let caption: String
    let time: Date
    let isShifted: Bool
    var isQuiet = false

    var body: some View {
        VStack(alignment: isQuiet ? .trailing : .leading, spacing: 4) {
            Caption(caption)
            Text(Self.digits.string(from: time))
                .font(Theme.mono(34, .bold))
                .monospacedDigit()
                .foregroundStyle(isShifted ? Theme.accent : isQuiet ? Theme.muted : Theme.text)
            Text(time.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
                .font(Theme.mono(12))
                .foregroundStyle(isQuiet ? Theme.faint : Theme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption) time \(time.formatted(date: .complete, time: .standard))")
    }
}

private struct FixedClock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Face(caption: "Container and Mac", time: context.date, isShifted: false)
            }
            Text("Follows the Mac, cannot be shifted")
                .font(Theme.mono(13, .bold))
            Text("This container has the label tug.clock=none, so it runs on the VM's own clock. To move its clock, recreate it without that label.")
                .font(Theme.mono(11))
                .foregroundStyle(Tone.muted)
                .lineSpacing(3)
                .frame(maxWidth: 520, alignment: .leading)
        }
    }
}
