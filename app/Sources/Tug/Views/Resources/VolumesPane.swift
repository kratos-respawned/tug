import SwiftUI

struct VolumesPane: View {
    let engine: any Engine
    @State private var selection: Set<Volume.ID> = []
    @State private var removing: [Volume] = []
    @State private var isPruning = false

    var body: some View {
        ResourcePane(engine: engine, loadable: engine.volumes, emptyTitle: "No volumes",
                     emptyDetail: "Named and anonymous volumes show here once a container creates one.") { volumes in
            Table(volumes, selection: $selection) {
                TableColumn("Name") { volume in
                    Text(volume.name).truncationMode(.middle).help(volume.name)
                }
                .width(min: 180, ideal: 300)
                TableColumn("Driver") { volume in Text(volume.driver).foregroundStyle(Tone.muted) }
                    .width(min: 50, ideal: 70)
                TableColumn("Size") { volume in Text(Format.bytes(volume.size)).foregroundStyle(Tone.muted).monospacedDigit() }
                    .width(min: 60, ideal: 80)
                    .alignment(.trailing)
                TableColumn("Created") { volume in Text(Format.age(volume.created)).foregroundStyle(Tone.muted) }
                    .width(min: 80, ideal: 110)
                TableColumn("Used By") { volume in UsedBy(names: volume.usedBy) }
                    .width(min: 80, ideal: 180)
            }
            .resourceTableStyle()
            .contextMenu(forSelectionType: Volume.ID.self) { ids in
                Button(ids.count > 1 ? "Remove \(ids.count) Volumes…" : "Remove…", role: .destructive) {
                    removing = volumes.filter { ids.contains($0.id) }
                }
            }
            .onDeleteCommand { removing = volumes.filter { selection.contains($0.id) } }
        }
        .navigationTitle("Volumes")
        .navigationSubtitle(engine.volumes.value.map { "\(Format.bytes($0.reduce(0) { $0 + $1.size })) on disk" } ?? "")
        .toolbar {
            if engine.state.isUp {
                ToolbarItem {
                    PruneButton(amount: Format.bytes(unused.reduce(0) { $0 + $1.size })) { isPruning = true }
                        .disabled(unused.isEmpty)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .confirmationDialog("Remove unused volumes?", isPresented: $isPruning) {
            Button("Prune \(Format.bytes(unused.reduce(0) { $0 + $1.size }))", role: .destructive) { engine.pruneVolumes() }
        } message: {
            Text("The data in \(Format.count(unused.count, "volume")) is deleted and cannot be brought back.")
        }
        .confirmationDialog(removing.count == 1 ? "Remove \(removing[0].name)?" : "Remove \(removing.count) volumes?",
                            isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
            Button("Remove", role: .destructive) {
                engine.removeVolumes(removing.filter(\.usedBy.isEmpty).map(\.id))
                selection.subtract(removing.map(\.id))
                removing = []
            }
        } message: {
            let inUse = removing.filter { !$0.usedBy.isEmpty }
            Text(inUse.isEmpty ? "Its data is deleted and cannot be brought back."
                 : "\(inUse.map(\.name).joined(separator: ", ")) is mounted by a container and stays.")
        }
    }

    private var unused: [Volume] { engine.volumes.value?.filter(\.usedBy.isEmpty) ?? [] }
}
