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
    static let panelWindow = "menu-bar-panel"
    let choice: EngineChoice
    @Environment(\.openWindow) private var openWindow
    @AppStorage("demoAppearance") private var appearance = DemoAppearance.system

    var body: some Commands {
        CommandMenu("Demo") {
            Picker("Engine", selection: Binding(get: { choice.scenario }, set: { choice.scenario = $0 })) {
                Text("Real Engine").tag(Scenario?.none)
                ForEach(Scenario.allCases) { Text($0.title).tag(Scenario?.some($0)) }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Appearance", selection: $appearance) {
                ForEach(DemoAppearance.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
            Button("Show Menu Bar Panel in a Window") { openWindow(id: Self.panelWindow) }
        }
    }
}

enum DemoAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var look: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
