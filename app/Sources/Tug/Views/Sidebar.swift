import SwiftUI

struct Sidebar: View {
    let engine: any Engine
    @Binding var pane: Pane?

    var body: some View {
        List(selection: $pane) {
            ForEach(Pane.lists) { pane in
                Label {
                    HStack {
                        Text(pane.title)
                        Spacer()
                        if let count = count(for: pane) {
                            Text(String(count)).font(Theme.mono(11)).foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: pane.symbol)
                }
                .tag(pane)
            }
        }
        .font(Theme.mono(12))
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                EngineStatus(engine: engine)
                Hairline()
                SettingsRow(isSelected: pane == .settings) { pane = .settings }
            }
        }
        .background(Theme.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
    }

    private func count(for pane: Pane) -> Int? {
        switch pane {
        case .containers: engine.containers.value?.count
        case .images: engine.images.value?.count
        case .volumes: engine.volumes.value?.count
        case .networks: engine.networks.value?.count
        case .settings: nil
        }
    }
}

private struct SettingsRow: View {
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            Label("Settings", systemImage: Pane.settings.symbol)
                .font(Theme.mono(12))
                .foregroundStyle(isSelected ? Theme.onAccent : Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(isSelected ? Theme.accent : isHovered ? Theme.hover : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(10)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
