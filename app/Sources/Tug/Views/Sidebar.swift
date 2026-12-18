import SwiftUI

// Plain rows rather than a List: a focused List paints its selection in the accent color, and the sidebar should stay quiet like Finder's.
struct Sidebar: View {
    let engine: any Engine
    @Binding var pane: Pane?

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                ForEach(Pane.lists) { item in
                    SidebarRow(pane: item, count: count(for: item), isSelected: pane == item) { pane = item }
                }
            }
            .padding(10)
            Spacer(minLength: 0)
            EngineStatus(engine: engine)
            Hairline()
            SidebarRow(pane: .settings, count: nil, isSelected: pane == .settings) { pane = .settings }
                .padding(10)
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
    }

    private func count(for pane: Pane) -> Int? {
        switch pane {
        case .containers: engine.containers.value?.count
        case .images: engine.images.value?.count
        case .volumes: engine.volumes.value?.count
        case .networks: engine.networks.value?.count
        case .machines: engine.machines.count
        case .vms: engine.virtualMachines.count
        case .android: engine.state.isUp ? engine.androids.count : nil
        case .settings: nil
        }
    }
}

private struct SidebarRow: View {
    let pane: Pane
    let count: Int?
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: pane.symbol)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.text)
                    .frame(width: 20)
                Text(pane.title)
                    .foregroundStyle(Theme.text)
                Spacer()
                if let count {
                    Text(String(count)).font(Theme.mono(11)).foregroundStyle(.secondary)
                }
            }
            .font(Theme.mono(12))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.primary.opacity(isSelected ? 0.1 : isHovered ? 0.05 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
