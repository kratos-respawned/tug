import AppKit

// The menu bar of a Linux app: its name, Edit actions that reach the app as Ctrl shortcuts, and the Window menu, whose
// Close asks the app to close that one window.
@MainActor
enum AppMenu {
    static func install(name: String) {
        let bar = NSMenu()
        bar.addItem(submenu(name, [
            item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"),
        ]))
        bar.addItem(submenu("Edit", [
            item("Undo", #selector(SurfaceView.undo(_:)), "z"),
            item("Redo", #selector(SurfaceView.redo(_:)), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(SurfaceView.cut(_:)), "x"),
            item("Copy", #selector(SurfaceView.copy(_:)), "c"),
            item("Paste", #selector(SurfaceView.paste(_:)), "v"),
            item("Select All", #selector(SurfaceView.selectAll(_:)), "a"),
        ]))
        let window = submenu("Window", [
            item("Close", #selector(ToplevelWindow.askAppToClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        bar.addItem(window)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = window.submenu
    }

    static func rename(_ name: String) {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
        appMenu.title = name
        appMenu.items.first?.title = "Hide \(name)"
        appMenu.items.last?.title = "Quit \(name)"
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
