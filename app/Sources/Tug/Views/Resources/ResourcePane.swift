import SwiftUI

struct ResourcePane<Value: Collection & Sendable, Content: View>: View {
    let engine: any Engine
    let loadable: Loadable<Value>
    let emptyTitle: String
    let emptyDetail: String
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if engine.state.isUp {
            LoadableView(loadable: loadable, isEmpty: \.isEmpty, emptyTitle: emptyTitle, emptyDetail: emptyDetail,
                         retry: engine.reload, content: content)
        } else {
            EngineDown(state: engine.state, start: engine.start)
        }
    }
}

struct UsedBy: View {
    let names: [String]

    var body: some View {
        if names.isEmpty {
            Text("unused").foregroundStyle(Tone.faint)
        } else {
            Text(names.count > 2 ? "\(names[0]) and \(names.count - 1) more" : names.joined(separator: ", "))
                .foregroundStyle(Tone.muted)
                .truncationMode(.middle)
                .help(names.joined(separator: "\n"))
        }
    }
}

extension View {
    func resourceTableStyle() -> some View {
        font(Theme.mono(12))
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .background(Theme.background)
    }
}

struct PruneButton: View {
    let amount: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("Prune")
                Text(amount).foregroundStyle(Tone.muted)
            }
        }
        .buttonStyle(FlatButtonStyle())
        .help("Remove what no container uses")
    }
}
