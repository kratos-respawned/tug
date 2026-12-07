import AppKit
import TugCore
import Virtualization

@MainActor
final class VMWindow: NSObject, NSWindowDelegate, NSMenuItemValidation {
    private let window: NSWindow
    private let view = VZVirtualMachineView()
    private let lifecycle: VMLifecycle
    private var sharp: Bool
    private var askedForFolders = false

    static func create(for vm: DesktopVM) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = vm.name
        window.contentMinSize = NSSize(width: 640, height: 400)
        window.collectionBehavior = .fullScreenPrimary
        window.isReleasedWhenClosed = false
        if !window.setFrameUsingName(vm.name) { window.center() }
        window.setFrameAutosaveName(vm.name)
        return window
    }

    static func displayPixels(of window: NSWindow, sharp: Bool) -> CGSize {
        let size = window.contentLayoutRect.size
        let scale = sharp ? window.backingScaleFactor : 1
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    init(window: NSWindow, lifecycle: VMLifecycle, sharp: Bool) {
        self.window = window
        self.lifecycle = lifecycle
        self.sharp = sharp
        super.init()
        view.automaticallyReconfiguresDisplay = sharp
        window.contentView = view
        window.delegate = self
    }

    // A headless VM gets its view only when shown, so the hidden window never resizes the guest's display.
    func show() {
        view.virtualMachine = lifecycle.machine
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSApp.activate()
        if !askedForFolders {
            askedForFolders = true
            Self.askForProtectedFolders()
        }
    }

    // macOS asks once per protected folder, and the guest's whole mac share waits on an unanswered question, so ask while the window is in front.
    private static func askForProtectedFolders() {
        DispatchQueue.global().async {
            for folder in ["Desktop", "Documents", "Downloads"] {
                _ = try? FileManager.default.contentsOfDirectory(at: URL.homeDirectory.appending(path: folder), includingPropertiesForKeys: nil)
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        Task {
            if await suspend() { lifecycle.end() }
        }
        return false
    }

    func windowDidResize(_ notification: Notification) {
        guard !sharp else { return }
        try? lifecycle.display?.reconfigure(sizeInPixels: Self.displayPixels(of: window, sharp: false))
    }

    func suspend() async -> Bool {
        window.subtitle = "Suspending"
        do {
            try await lifecycle.suspend()
            return true
        } catch {
            window.subtitle = ""
            let alert = NSAlert()
            alert.messageText = "\(lifecycle.vm.name) could not be suspended"
            alert.informativeText = "\(error.localizedDescription)\n\nIt keeps running. Shut it down from the VM menu to free its memory."
            alert.beginSheetModal(for: window) { _ in }
            return false
        }
    }

    @objc func stopVM(_ sender: Any?) {
        window.subtitle = "Shutting down"
        Task { try? await lifecycle.stop(force: false) }
    }

    @objc func toggleSharp(_ sender: NSMenuItem) {
        sharp.toggle()
        view.automaticallyReconfiguresDisplay = sharp
        try? lifecycle.display?.reconfigure(sizeInPixels: Self.displayPixels(of: window, sharp: sharp))
        if var settings = try? lifecycle.vm.settings() {
            settings.sharp = sharp
            try? lifecycle.vm.save(settings)
        }
    }

    @objc func toggleSystemKeys(_ sender: NSMenuItem) {
        view.capturesSystemKeys.toggle()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleSharp(_:)): item.state = sharp ? .on : .off
        case #selector(toggleSystemKeys(_:)): item.state = view.capturesSystemKeys ? .on : .off
        default: break
        }
        return true
    }
}
