import AppKit
import SwiftUI

// Fades its content in and out with a Core Animation loop, which the window server runs on its own.
// A SwiftUI repeatForever animation instead redraws the view, and the table around it, every frame,
// even while the window cannot be seen.
struct Pulse<Content: View>: NSViewRepresentable {
    let lowest: Float
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> NSView {
        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.wantsLayer = true
        view.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: view.leadingAnchor), hosting.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: view.topAnchor), hosting.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = lowest
        fade.duration = 0.7
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.isRemovedOnCompletion = false
        view.layer?.add(fade, forKey: "pulse")
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view.subviews.first as? NSHostingView<Content>)?.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: view.subviews.first?.fittingSize ?? .zero)
    }
}
