import SwiftUI

@main
struct TugApp: App {
    @State private var choice = EngineChoice()
    @State private var navigation = Navigation()

    var body: some Scene {
        Window("Tug", id: "main") {
            MainWindow(engine: choice.current, navigation: navigation)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            AppCommands(navigation: navigation)
            DemoMenu(choice: choice)
        }

        MenuBarExtra {
            MenuBarPanel(engine: choice.current, navigation: navigation)
        } label: {
            Image(nsImage: MenuBarGlyph.image)
        }
        .menuBarExtraStyle(.window)

        Window("Menu Bar Panel", id: DemoMenu.panelWindow) {
            MenuBarPanel(engine: choice.current, navigation: navigation)
        }
        .windowResizability(.contentSize)
    }
}
