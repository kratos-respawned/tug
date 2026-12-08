import SwiftUI

struct ImagesPane: View {
    let engine: any Engine
    let navigation: Navigation
    @State private var selection: Set<ContainerImage.ID> = []
    @State private var removing: [ContainerImage] = []
    @State private var isPruning = false
    @State private var isPulling = false

    var body: some View {
        ResourcePane(engine: engine, loadable: engine.images, emptyTitle: "No images",
                     emptyDetail: "Images you pull or build show here. Pull one to get started.") { images in
            Table(images, selection: $selection) {
                TableColumn("Repository") { image in
                    Text(image.repository)
                        .foregroundStyle(image.repository == "<none>" ? Tone.faint : Tone.text)
                        .truncationMode(.middle)
                        .help(image.repository)
                }
                .width(min: 150, ideal: 210)
                TableColumn("Tag") { image in
                    Text(image.tags.joined(separator: ", ")).foregroundStyle(Tone.muted).truncationMode(.middle).help(image.tags.joined(separator: ", "))
                }
                    .width(min: 60, ideal: 100)
                TableColumn("ID") { image in Text(image.shortID).foregroundStyle(Tone.faint) }
                    .width(min: 60, ideal: 90)
                TableColumn("Arch") { image in
                    if image.architecture == "arm64" { Text("arm64").foregroundStyle(Tone.muted) } else { Tag(text: "x86 · amd64") }
                }
                .width(min: 60, ideal: 90)
                TableColumn("Size") { image in Text(Format.diskSize(image.size)).foregroundStyle(Tone.muted).monospacedDigit() }
                    .width(min: 60, ideal: 70)
                    .alignment(.trailing)
                TableColumn("Created") { image in Text(Format.age(image.created)).foregroundStyle(Tone.muted) }
                    .width(min: 80, ideal: 100)
                TableColumn("Used By") { image in UsedBy(names: image.usedBy) }
                    .width(min: 80, ideal: 90)
            }
            .resourceTableStyle()
            .contextMenu(forSelectionType: ContainerImage.ID.self) { ids in
                Button(ids.count > 1 ? "Remove \(ids.count) Images…" : "Remove…", role: .destructive) {
                    removing = images.filter { ids.contains($0.id) }
                }
                if ids.count == 1, let id = ids.first {
                    Button("Copy ID") { navigation.copy(id, saying: "Copied the image id") }
                }
            }
            .onDeleteCommand { removing = images.filter { selection.contains($0.id) } }
        }
        .navigationTitle("Images")
        .navigationSubtitle(subtitle)
        .toolbar {
            if engine.state.isUp {
                ToolbarItem {
                    Button("Pull") { isPulling = true }
                        .buttonStyle(FlatButtonStyle(kind: .primary))
                        .help("Pull an image")
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem {
                    PruneButton(amount: Format.diskSize(reclaimable)) { isPruning = true }
                        .disabled(reclaimable == 0)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .sheet(isPresented: $isPulling) { PullSheet(engine: engine) }
        .confirmationDialog("Remove unused images?", isPresented: $isPruning) {
            Button("Prune \(Format.diskSize(reclaimable))", role: .destructive) { engine.pruneImages() }
        } message: {
            Text("\(Format.count(unused.count, "image")) that no container uses will be removed.")
        }
        .confirmationDialog(removeTitle, isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
            Button("Remove", role: .destructive) {
                engine.removeImages(removing.filter(\.usedBy.isEmpty).map(\.id))
                selection.subtract(removing.map(\.id))
                removing = []
            }
        } message: {
            let inUse = removing.filter { !$0.usedBy.isEmpty }
            Text(inUse.isEmpty ? "This frees \(Format.diskSize(removing.reduce(0) { $0 + $1.size }))."
                 : "\(inUse.map(\.reference).joined(separator: ", ")) is used by a container and stays.")
        }
    }

    private var unused: [ContainerImage] { engine.images.value?.filter(\.usedBy.isEmpty) ?? [] }
    private var reclaimable: Int64 { unused.reduce(0) { $0 + $1.size } }

    private var subtitle: String {
        guard let images = engine.images.value else { return "" }
        let total = Format.diskSize(images.reduce(0) { $0 + $1.size })
        return reclaimable == 0 ? "\(total), all in use" : "\(total), \(Format.diskSize(reclaimable)) unused"
    }

    private var removeTitle: String {
        removing.count == 1 ? "Remove \(removing[0].reference)?" : "Remove \(removing.count) images?"
    }
}
