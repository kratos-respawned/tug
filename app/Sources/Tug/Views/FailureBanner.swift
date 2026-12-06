import SwiftUI

// The engine's own words when something the user asked for failed. It stays until read, or for eight seconds.
struct FailureBanner: View {
    let failure: EngineFailure?
    @State private var dismissed: EngineFailure.ID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let failure, failure.id != dismissed {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(failure.text)
                        .font(Theme.mono(11, .bold))
                        .foregroundStyle(Theme.onAccent)
                        .lineLimit(4)
                        .textSelection(.enabled)
                    Button { dismissed = failure.id } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.onAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: 560, alignment: .leading)
                .background(Theme.accent, in: .rect(cornerRadius: 6))
                .id(failure.id)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                .task(id: failure.id) {
                    try? await Task.sleep(for: .seconds(8))
                    dismissed = failure.id
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: failure?.id == dismissed ? nil : failure?.id)
    }
}
