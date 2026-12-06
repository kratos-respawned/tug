import AppKit
import SwiftUI

nonisolated enum Theme {
    static let background = color(light: 0xFFFFFF, dark: 0x141211)
    static let sidebar = color(light: 0xFAFAF9, dark: 0x181615)
    static let surface = color(light: 0xF5F5F4, dark: 0x1C1A19)
    static let border = color(light: 0xE7E5E4, dark: 0x2A2725)
    static let text = color(light: 0x0C0A09, dark: 0xE7E5E4)
    static let muted = color(light: 0x79716B, dark: 0x8A837E)
    static let faint = color(light: 0xA8A29E, dark: 0x5A5450)
    static let hover = color(light: 0xF5F5F4, dark: 0x221F1D)
    static let accent = Color(hex: 0xF54900)
    static let accentSoft = color(light: 0xFFF1E8, dark: 0x2B1A12)
    static let onAccent = Color.white

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("JetBrains Mono", size: size).weight(weight)
    }

    private static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

extension NSColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension Color {
    nonisolated init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

struct Caption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Theme.mono(10, .bold))
            .kerning(0.8)
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
    }
}

struct Hairline: View {
    var body: some View {
        Theme.border.frame(height: 1)
    }
}

nonisolated struct Tone: ShapeStyle {
    static let text = Tone(color: Theme.text)
    static let muted = Tone(color: Theme.muted)
    static let faint = Tone(color: Theme.faint)
    static let accent = Tone(color: Theme.accent)

    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.backgroundProminence == .increased ? .white : color
    }
}
