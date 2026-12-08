import AppKit
import TugCore

@MainActor
final class Helper: NSObject, NSApplicationDelegate {
    private let vm: DesktopVM
    private let headless: Bool
    private var lifecycle: VMLifecycle?
    private var control: VMControl?
    private var window: VMWindow?
    private let guestTools = GuestTools()

    init(vm: DesktopVM, headless: Bool) {
        self.vm = vm
        self.headless = headless
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                try await start()
            } catch {
                log("\(vm.name) could not start: \(error.localizedDescription)")
                HelperLock.release(vm)
                exit(1)
            }
        }
    }

    private func start() async throws {
        let sharp = try vm.settings().sharp
        let nativeWindow = VMWindow.create(for: vm)
        let display = headless ? CGSize(width: 1920, height: 1200) : VMWindow.displayPixels(of: nativeWindow, sharp: sharp)
        let lifecycle = VMLifecycle(vm: vm, configuration: try VMConfiguration.make(for: vm, displayPixels: display))
        let window = VMWindow(window: nativeWindow, lifecycle: lifecycle, sharp: sharp)
        let control = VMControl(lifecycle: lifecycle, guestTools: guestTools) { window.show() }
        self.lifecycle = lifecycle
        self.window = window
        self.control = control
        NSApp.mainMenu = menu(for: window)
        GuestTools.placeInstallFolder()
        try await lifecycle.begin()
        guestTools.listen(in: lifecycle.machine)
        try control.listen()
        if !headless { window.show() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let window else { return .terminateNow }
        Task { NSApp.reply(toApplicationShouldTerminate: await window.suspend()) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        HelperLock.release(vm)
    }

    private func menu(for window: VMWindow) -> NSMenu {
        let bar = NSMenu()
        bar.addSubmenu("Tug VM", items: [
            NSMenuItem(title: "Hide \(vm.name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            .separator(),
            NSMenuItem(title: "Suspend and Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"),
        ])
        bar.addSubmenu("VM", items: [
            NSMenuItem(title: "Suspend", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
            NSMenuItem(title: "Shut Down", target: window, action: #selector(VMWindow.stopVM(_:))),
        ])
        let fullScreen = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        bar.addSubmenu("View", items: [
            NSMenuItem(title: "Sharp", target: window, action: #selector(VMWindow.toggleSharp(_:))),
            NSMenuItem(title: "Capture System Keys", target: window, action: #selector(VMWindow.toggleSystemKeys(_:))),
            .separator(),
            fullScreen,
        ])
        return bar
    }
}

extension NSMenu {
    func addSubmenu(_ title: String, items: [NSMenuItem]) {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    }
}

extension NSMenuItem {
    convenience init(title: String, target: AnyObject, action: Selector) {
        self.init(title: title, action: action, keyEquivalent: "")
        self.target = target
    }
}

let arguments = CommandLine.arguments.dropFirst()
guard let name = arguments.first(where: { !$0.hasPrefix("-") }) else {
    log("usage: tugvm <name> [--headless]")
    exit(2)
}
let vm: DesktopVM
do {
    vm = try VMStore.vm(named: name)
} catch {
    log("\(error)")
    exit(1)
}
guard HelperLock.take(vm) else {
    log("\(name) is already running")
    exit(1)
}
let headless = arguments.contains("--headless")
NSWindow.allowsAutomaticWindowTabbing = false
let helper = Helper(vm: vm, headless: headless)
NSApplication.shared.setActivationPolicy(headless ? .accessory : .regular)
NSApplication.shared.delegate = helper
NSApplication.shared.run()
