import SwiftUI

struct FlatButtonStyle: ButtonStyle {
    enum Kind { case primary, plain, quiet }
    var kind = Kind.plain

    func makeBody(configuration: Configuration) -> some View {
        FlatButtonBody(configuration: configuration, kind: kind)
    }
}

private struct FlatButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: FlatButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(Theme.mono(11, .bold))
            .textCase(.uppercase)
            .kerning(0.6)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .quiet ? 6 : 10)
            .frame(minHeight: 24)
            .background(background, in: .rect(cornerRadius: 5))
            .overlay {
                if kind == .plain { RoundedRectangle(cornerRadius: 5).strokeBorder(isHovered ? Theme.muted : Theme.border) }
            }
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: Theme.onAccent
        case .plain: Theme.text
        case .quiet: isHovered ? Theme.text : Theme.muted
        }
    }

    private var background: Color {
        switch kind {
        case .primary: configuration.isPressed ? Theme.accent.mix(with: .black, by: 0.12) : Theme.accent
        case .plain: isHovered ? Theme.hover : .clear
        case .quiet: isHovered ? Theme.hover : .clear
        }
    }
}

struct IconButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(_ title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 14)
        }
        .buttonStyle(FlatButtonStyle(kind: .plain))
        .help(title)
        .accessibilityLabel(title)
    }
}

struct Tag: View {
    let text: String
    var isAccent = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let onSelection = prominence == .increased
        Text(text)
            .font(Theme.mono(10, .bold))
            .kerning(0.4)
            .foregroundStyle(isAccent ? Tone.accent : Tone.muted)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(isAccent && !onSelection ? Theme.accentSoft : .clear, in: .rect(cornerRadius: 3))
            .overlay {
                if !isAccent || onSelection { RoundedRectangle(cornerRadius: 3).strokeBorder(onSelection ? Color.white : Theme.border) }
            }
            .fixedSize()
    }
}

struct Meter: View {
    let fraction: Double
    var fill: Color?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Theme.border
                (fill ?? (fraction > 0.85 ? Theme.accent : Theme.text))
                    .frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }
        .frame(height: 3)
        .clipShape(.rect(cornerRadius: 1.5))
        .animation(.easeOut(duration: 0.4), value: fraction)
    }
}

extension View {
    func fieldBox(isFocused: Bool) -> some View {
        textFieldStyle(.plain)
            .font(Theme.mono(13))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isFocused ? Theme.accent : Theme.border))
    }
}
