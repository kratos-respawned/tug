import SwiftUI

struct NetworksPane: View {
    let engine: any Engine
    @State private var selection: Set<Network.ID> = []
    @State private var removing: [Network] = []
    @State private var isPruning = false

    var body: some View {
        ResourcePane(engine: engine, loadable: engine.networks, emptyTitle: "No networks",
                     emptyDetail: "Docker's own bridge, host and none networks show here once the engine runs.") { networks in
            Table(networks, selection: $selection) {
                TableColumn("Name") { network in
                    HStack(spacing: 8) {
                        Text(network.name)
                        if network.isBuiltIn { Tag(text: "built in") }
                    }
                }
                .width(min: 160, ideal: 240)
                TableColumn("Driver") { network in Text(network.driver).foregroundStyle(Theme.muted) }
                    .width(min: 50, ideal: 70)
                TableColumn("Subnet") { network in Text(network.subnet ?? "").foregroundStyle(Theme.muted) }
                    .width(min: 90, ideal: 130)
                TableColumn("Gateway") { network in Text(network.gateway ?? "").foregroundStyle(Theme.muted) }
                    .width(min: 80, ideal: 110)
                TableColumn("Used By") { network in UsedBy(names: network.usedBy) }
                    .width(min: 80, ideal: 220)
            }
            .resourceTableStyle()
            .contextMenu(forSelectionType: Network.ID.self) { ids in
                let chosen = networks.filter { ids.contains($0.id) }
                Button(ids.count > 1 ? "Remove \(ids.count) Networks…" : "Remove…", role: .destructive) { removing = chosen }
                    .disabled(chosen.allSatisfy(\.isBuiltIn))
            }
            .onDeleteCommand { removing = networks.filter { selection.contains($0.id) && !$0.isBuiltIn } }
        }
        .navigationTitle("Networks")
        .navigationSubtitle("VM subnet \(engine.settings.subnet)/24")
        .toolbar {
            Button("Prune", systemImage: "scissors") { isPruning = true }
                .help("Remove networks no container uses")
                .disabled(unused.isEmpty)
        }
        .confirmationDialog("Remove unused networks?", isPresented: $isPruning) {
            Button("Prune \(Format.count(unused.count, "Network"))", role: .destructive) { engine.pruneNetworks() }
        } message: {
            Text(unused.map(\.name).joined(separator: ", "))
        }
        .confirmationDialog(removing.count == 1 ? "Remove \(removing[0].name)?" : "Remove \(removing.count) networks?",
                            isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
            Button("Remove", role: .destructive) {
                engine.removeNetworks(removing.filter { $0.usedBy.isEmpty && !$0.isBuiltIn }.map(\.id))
                selection.subtract(removing.map(\.id))
                removing = []
            }
        } message: {
            let inUse = removing.filter { !$0.usedBy.isEmpty }
            Text(inUse.isEmpty ? "Containers can no longer join it." : "\(inUse.map(\.name).joined(separator: ", ")) has containers on it and stays.")
        }
    }

    private var unused: [Network] { engine.networks.value?.filter { $0.usedBy.isEmpty && !$0.isBuiltIn } ?? [] }
}
