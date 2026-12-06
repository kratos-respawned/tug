import SwiftUI

struct StateMessage<Actions: View>: View {
    let title: String
    let detail: String
    var sky = TugMark.Sky.day
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            TugMark(sky: sky).frame(width: 150)
                .padding(.bottom, 8)
            Text(title)
                .font(Theme.mono(13, .bold))
                .foregroundStyle(Tone.text)
            Text(detail)
                .font(Theme.mono(11))
                .foregroundStyle(Tone.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 380)
            actions.padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

extension StateMessage where Actions == EmptyView {
    init(title: String, detail: String, sky: TugMark.Sky = .day) {
        self.init(title: title, detail: detail, sky: sky) { EmptyView() }
    }
}

struct LoadingList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<9, id: \.self) { row in
                HStack(spacing: 24) {
                    bar(width: [168, 220, 140, 196, 120, 240, 180, 150, 204][row])
                    bar(width: 132)
                    Spacer()
                    bar(width: 44)
                    bar(width: 52)
                }
                .frame(height: 28)
                .padding(.horizontal, 20)
            }
            Spacer()
        }
        .padding(.top, 34)
        .opacity(lit ? 1 : 0.45)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .accessibilityElement()
        .accessibilityLabel("Loading")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { lit = true }
        }
    }

    private func bar(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(Theme.border).frame(width: width, height: 8)
    }
}

struct LoadableView<Value: Sendable, Content: View>: View {
    let loadable: Loadable<Value>
    let isEmpty: (Value) -> Bool
    let emptyTitle: String
    let emptyDetail: String
    let retry: () -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch loadable {
        case .loading:
            LoadingList()
        case .failed(let message):
            StateMessage(title: "Cannot reach the engine", detail: message, sky: .night) {
                Button("Try Again", action: retry).buttonStyle(FlatButtonStyle(kind: .primary))
            }
        case .loaded(let value) where isEmpty(value):
            StateMessage(title: emptyTitle, detail: emptyDetail)
        case .loaded(let value):
            content(value)
        }
    }
}

struct EngineDown: View {
    let state: EngineState
    let start: () -> Void

    var body: some View {
        switch state {
        case .starting:
            StateMessage(title: "Starting the engine", detail: "Booting the VM and dockerd. This takes about two seconds.", sky: .rising)
        case .stopping:
            StateMessage(title: "Stopping the engine", detail: "Stopping containers, then the VM.", sky: .night)
        case .idle:
            StateMessage(title: "Idle", detail: "Nothing ran for a minute, so Tug stopped the VM. Any docker command starts it again.", sky: .night) {
                Button("Start Now", action: start).buttonStyle(FlatButtonStyle(kind: .primary))
            }
        case .notInstalled:
            StateMessage(title: "Tug is not installed",
                         detail: "Run tug install in a terminal. It sets up the engine that starts when Docker is used.", sky: .night)
        default:
            StateMessage(title: "The engine is stopped", detail: "Your images, containers and volumes are kept. Start the engine to see them.", sky: .night) {
                Button("Start Engine", action: start).buttonStyle(FlatButtonStyle(kind: .primary))
            }
        }
    }
}
