import AppKit

// Whether any of the app's windows can be seen, so measuring stops while nobody looks.
final class WindowsOnScreen {
    private let changed: (Bool) -> Void
    private var observers: [any NSObjectProtocol] = []
    private(set) var areVisible = false

    init(changed: @escaping (Bool) -> Void) {
        self.changed = changed
        let center = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification,
                     NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            // A later turn, because willClose arrives while the closing window still counts as visible.
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.update() }
            })
        }
        Task { @MainActor in update() }
    }

    private func update() {
        // Menu bar extras keep a status item window that never becomes key; it does not count.
        let visible = !NSApp.isHidden && NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) && $0.canBecomeKey }
        guard visible != areVisible else { return }
        areVisible = visible
        changed(visible)
    }
}
