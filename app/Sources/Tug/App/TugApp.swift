import SwiftUI

@main
struct TugApp: App {
    @NSApplicationDelegateAdaptor private var app: AppDelegate
    @State private var navigation = Navigation()

    var body: some Scene {
        Window("Tug", id: "main") {
            MainWindow(engine: app.choice.current, navigation: navigation)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            AppCommands(navigation: navigation)
            DemoMenu(choice: app.choice)
        }

        MenuBarExtra {
            MenuBarPanel(engine: app.choice.current, navigation: navigation)
        } label: {
            Image(nsImage: MenuBarGlyph.image)
        }
        .menuBarExtraStyle(.window)

        Window("Menu Bar Panel", id: DemoMenu.panelWindow) {
            MenuBarPanel(engine: app.choice.current, navigation: navigation)
        }
        .windowResizability(.contentSize)
    }
}
