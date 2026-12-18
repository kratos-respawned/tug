import SwiftUI

struct MainWindow: View {
    let engine: any Engine
    @Bindable var navigation: Navigation
    @AppStorage("demoAppearance") private var appearance = DemoAppearance.system

    var body: some View {
        NavigationSplitView {
            Sidebar(engine: engine, pane: $navigation.pane)
        } detail: {
            detail
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .frame(minWidth: 760, maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                FailureBanner(failure: engine.failure)
                NoteBanner(note: navigation.note)
            }
        }
        .frame(minHeight: 560)
        .onChange(of: appearance, initial: true) { NSApp.appearance = appearance.look }
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.pane ?? .containers {
        case .containers: ContainersPane(engine: engine, navigation: navigation)
        case .images: ImagesPane(engine: engine, navigation: navigation)
        case .volumes: VolumesPane(engine: engine)
        case .networks: NetworksPane(engine: engine)
        case .machines: MachinesPane(engine: engine, navigation: navigation)
        case .vms: VMsPane(engine: engine, navigation: navigation)
        case .android: AndroidPane(engine: engine, navigation: navigation)
        case .settings: SettingsPane(engine: engine)
        }
    }
}

private struct NoteBanner: View {
    let note: Navigation.Note?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let note {
                Text(note.text)
                    .font(Theme.mono(11, .bold))
                    .foregroundStyle(Theme.background)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.text, in: .rect(cornerRadius: 6))
                    .id(note.id)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.bottom, 18)
        .animation(.easeOut(duration: 0.2), value: note)
        .allowsHitTesting(false)
    }
}
