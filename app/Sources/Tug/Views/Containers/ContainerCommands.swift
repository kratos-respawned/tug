import SwiftUI

struct ContainerCommands {
    let engine: any Engine
    let navigation: Navigation
    let askToRemove: ([Container]) -> Void

    func run(_ action: ContainerAction, _ containers: [Container]) {
        if action == .remove { return askToRemove(containers) }
        engine.perform(action, on: containers.map(\.id))
    }

    func openTerminal(_ container: Container) {
        guard !engine.isDemo else { return navigation.show("Demo: a shell in \(container.name) opens in Terminal here") }
        do {
            try Terminal.openShell(in: container)
        } catch {
            navigation.show("Could not open a terminal: \(error.localizedDescription)")
        }
    }

    func open(_ port: PublishedPort, of container: Container) {
        if port.isWeb {
            guard !engine.isDemo else { return navigation.show("Demo: \(port.link.absoluteString) opens in your browser here") }
            NSWorkspace.shared.open(port.link)
        } else {
            navigation.copy("localhost:\(port.host)", saying: "Copied localhost:\(port.host)")
        }
    }

    func copyID(_ container: Container) {
        navigation.copy(container.id, saying: "Copied the id of \(container.name)")
    }
}

struct ContainerMenu: View {
    let containers: [Container]
    let commands: ContainerCommands

    var body: some View {
        if containers.contains(where: \.state.canStart) {
            Button("Start") { commands.run(.start, containers) }
        }
        if containers.contains(where: { !$0.state.canStart }) {
            Button("Stop") { commands.run(.stop, containers) }
        }
        Button("Restart") { commands.run(.restart, containers) }
        if containers.count == 1, let container = containers.first {
            Divider()
            Button("Open Terminal") { commands.openTerminal(container) }
                .disabled(!container.state.isRunning)
            if let port = container.webPort {
                Button("Open localhost:\(port.host) in Browser") { commands.open(port, of: container) }
            }
            Button("Copy ID") { commands.copyID(container) }
            if commands.engine.canSwitchTranslator, case .x86(_, let next) = container.platform {
                Divider()
                Picker("Translator on Next Start", selection: Binding(
                    get: { next }, set: { commands.engine.setTranslator($0, for: container.id) })) {
                    ForEach(Translator.allCases, id: \.self) { Text($0.title) }
                }
            }
        }
        Divider()
        Button(containers.count == 1 ? "Remove…" : "Remove \(containers.count) Containers…", role: .destructive) {
            commands.run(.remove, containers)
        }
    }
}
