import SwiftUI

@main
struct TugApp: App {
    @State private var engine = StubEngine()
    @State private var navigation = Navigation()

    var body: some Scene {
        Window("Tug", id: "main") {
            MainWindow(engine: engine, navigation: navigation)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            AppCommands(navigation: navigation)
            DemoMenu(engine: engine)
        }

        MenuBarExtra {
            MenuBarPanel(engine: engine, navigation: navigation)
        } label: {
            Image(nsImage: MenuBarGlyph.image)
        }
        .menuBarExtraStyle(.window)

        Window("Menu Bar Panel", id: DemoMenu.panelWindow) {
            MenuBarPanel(engine: engine, navigation: navigation)
        }
        .windowResizability(.contentSize)
    }
}
