import SwiftUI

struct ClockRuler: View {
    let offset: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let marks: [TimeInterval] = [-30 * 86_400, -86_400, -3_600, 0, 3_600, 86_400, 30 * 86_400]
    private static let reach = log10(1 + 400 * 86_400 / 60.0)

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                Theme.border.frame(height: 1).offset(y: 14)
                ForEach(Self.marks, id: \.self) { mark in
                    VStack(spacing: 6) {
                        Theme.faint.frame(width: 1, height: mark == 0 ? 14 : 8)
                        Text(mark == 0 ? "Mac" : ClockWords.short(mark))
                            .font(Theme.mono(10))
                            .foregroundStyle(mark == 0 ? Theme.text : Theme.faint)
                            .fixedSize()
                    }
                    .frame(width: 60)
                    .offset(x: Self.position(mark) * width - 30, y: mark == 0 ? 7 : 11)
                }
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 4, height: 22)
                    .offset(x: Self.position(offset) * width - 2, y: 3)
                    .opacity(offset == 0 ? 0 : 1)
                    .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.15), value: offset)
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 30)
        .accessibilityElement()
        .accessibilityLabel("Clock offset \(ClockWords.offset(offset))")
    }

    private static func position(_ offset: TimeInterval) -> CGFloat {
        let scaled = log10(1 + abs(offset) / 60) / reach
        return 0.5 + CGFloat(min(1, scaled) * (offset < 0 ? -0.5 : 0.5))
    }
}

struct ClockControls: View {
    let offset: TimeInterval
    let move: (TimeInterval?) -> Void
    @State private var moment = Date.now

    private static let presets: [TimeInterval] = [-30 * 86_400, -86_400, -3_600, 3_600, 86_400, 30 * 86_400]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Move") {
                HStack(spacing: 6) {
                    ForEach(Self.presets.prefix(3), id: \.self, content: preset)
                    Theme.border.frame(width: 1, height: 18).padding(.horizontal, 4)
                    ForEach(Self.presets.suffix(3), id: \.self, content: preset)
                }
            }
            row("Set to") {
                HStack(spacing: 8) {
                    DatePicker("Moment", selection: $moment, displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.field)
                        .labelsHidden()
                        .font(Theme.mono(12))
                    Button("Move") { move(moment.timeIntervalSinceNow) }
                        .buttonStyle(FlatButtonStyle())
                        .help("Move the clock so it reads this moment now")
                }
            }
            row("Reset") {
                Button("Follow the Mac") { move(nil) }
                    .buttonStyle(FlatButtonStyle(kind: offset == 0 ? .plain : .primary))
                    .disabled(offset == 0)
            }
        }
        .onAppear { moment = .now.addingTimeInterval(offset) }
        .onChange(of: offset) { moment = .now.addingTimeInterval(offset) }
    }

    private func preset(_ value: TimeInterval) -> some View {
        Button(ClockWords.short(value)) { move(value) }
            .buttonStyle(FlatButtonStyle(kind: abs(offset - value) < 1 ? .primary : .plain))
            .help("Move the clock \(ClockWords.offset(value).lowercased()) the Mac")
            .accessibilityLabel("Move clock \(ClockWords.offset(value))")
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 16) {
            Caption(title).frame(width: 64, alignment: .leading)
            content()
        }
    }
}
