import AppKit

// Tells the app when to draw its next frame: at the display's refresh after a frame went on screen, and never while
// the window cannot be seen. An idle window has its display link paused.
@MainActor
final class FramePacer: NSObject {
    private let view: NSView
    private let window: NSWindow
    private let frameDone: () -> Void
    private var link: CADisplayLink?
    private var owed = false

    init(view: NSView, window: NSWindow, frameDone: @escaping () -> Void) {
        self.view = view
        self.window = window
        self.frameDone = frameDone
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification,
                                               object: window)
    }

    func framePresented() {
        owed = true
        if link == nil {
            // A display link follows the screen of the window its view is on, so it is made once the window is.
            link = view.displayLink(target: self, selector: #selector(refresh))
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = !isVisible
    }

    func stop() {
        link?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    private var isVisible: Bool {
        window.occlusionState.contains(.visible) && !window.isMiniaturized
    }

    @objc private func visibilityChanged() {
        link?.isPaused = !(owed && isVisible)
    }

    @objc private func refresh() {
        link?.isPaused = true
        guard owed, isVisible else { return }
        owed = false
        frameDone()
    }
}
