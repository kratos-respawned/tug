import AppKit
import SwiftUI

nonisolated struct Boat: Shape {
    static let frame = CGRect(x: 200, y: 300, width: 624, height: 390)
    private static let parts: [[CGPoint]] = [
        [(252, 612), (632, 612), (772, 550), (722, 690), (252, 690)],
        [(392, 634), (392, 422), (467, 446), (467, 634)],
        [(514, 516), (674, 516), (674, 636), (514, 636)],
        [(500, 494), (688, 494), (688, 518), (500, 518)],
        [(584, 432), (604, 432), (604, 494), (584, 494)],
    ].map { $0.map { CGPoint(x: $0.0, y: $0.1) } }

    var withSea = true

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for part in Self.parts { path.addLines(part); path.closeSubpath() }
        if withSea { path.addRect(CGRect(x: 200, y: 636, width: 624, height: 54)) }
        return path.applying(Self.fit(in: rect))
    }

    static func fit(in rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width / frame.width, rect.height / frame.height)
        return CGAffineTransform(translationX: rect.midX - frame.midX * scale, y: rect.midY - frame.midY * scale).scaledBy(x: scale, y: scale)
    }
}

nonisolated struct Sun: Shape {
    func path(in rect: CGRect) -> Path {
        Path(ellipseIn: CGRect(x: 300, y: 328, width: 424, height: 424))
            .intersection(Path(CGRect(x: 0, y: 0, width: 1024, height: 636)))
            .applying(Boat.fit(in: rect))
    }
}

struct TugMark: View {
    enum Sky { case day, rising, night }

    var sky = Sky.day
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sunOffset: CGFloat = 0

    var body: some View {
        ZStack {
            if sky != .night { Sun().fill(Theme.accent).offset(y: sunOffset) }
            Boat().fill(Theme.text)
        }
        .clipped()
        .aspectRatio(Boat.frame.width / Boat.frame.height, contentMode: .fit)
        .accessibilityHidden(true)
        .task(id: sky) {
            guard sky == .rising, !reduceMotion else { sunOffset = 0; return }
            sunOffset = 18
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { sunOffset = -4 }
        }
    }
}

enum MenuBarGlyph {
    static let image: NSImage = {
        let size = NSSize(width: 22, height: 16)
        let image = NSImage(size: size, flipped: true) { rect in
            let path = Boat().path(in: rect.insetBy(dx: 0, dy: 1))
            NSColor.black.setFill()
            NSBezierPath(cgPath: path.cgPath).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tug"
        return image
    }()
}
