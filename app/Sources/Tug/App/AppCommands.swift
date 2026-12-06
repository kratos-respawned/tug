import SwiftUI

struct AppCommands: Commands {
    let navigation: Navigation
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { show(.settings) }
                .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .textEditing) {
            Button("Find in Logs") {
                openWindow(id: "main")
                navigation.findInLogs()
            }
            .keyboardShortcut("f")
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(Pane.lists.enumerated()), id: \.element) { index, pane in
                Button(pane.title) { show(pane) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
        }
    }

    private func show(_ pane: Pane) {
        navigation.pane = pane
        openWindow(id: "main")
    }
}

struct DemoMenu: Commands {
    let engine: StubEngine

    var body: some Commands {
        CommandMenu("Demo") {
            Picker("Scenario", selection: Binding(get: { engine.scenario }, set: { engine.show($0) })) {
                ForEach(Scenario.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }
}
