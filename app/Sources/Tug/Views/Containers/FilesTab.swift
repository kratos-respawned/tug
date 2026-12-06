import SwiftUI

struct FilesTab: View {
    let container: Container
    let engine: any Engine
    @State private var tree: [FileNode]?
    @State private var selection: FileNode.ID?

    var body: some View {
        Group {
            if let tree {
                Table(tree, children: \.children, selection: $selection) {
                    TableColumn("Name") { node in
                        Label {
                            Text(node.name)
                        } icon: {
                            Image(systemName: node.children == nil ? "doc" : "folder")
                                .foregroundStyle(node.children == nil ? Theme.muted : Theme.accent)
                        }
                    }
                    .width(min: 200, ideal: 360)
                    TableColumn("Size") { node in
                        Text(node.size.map(Format.bytes) ?? "").foregroundStyle(Theme.muted).monospacedDigit()
                    }
                    .width(min: 60, ideal: 90)
                    .alignment(.trailing)
                    TableColumn("Mode") { node in Text(node.mode).foregroundStyle(Theme.muted) }
                        .width(min: 90, ideal: 110)
                }
                .font(Theme.mono(12))
                .tableStyle(.inset(alternatesRowBackgrounds: false))
                .scrollContentBackground(.hidden)
            } else {
                LoadingList()
            }
        }
        .task(id: container.id) { tree = await engine.files(of: container.id) }
    }
}
