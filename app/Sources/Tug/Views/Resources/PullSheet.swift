import SwiftUI

struct PullSheet: View {
    let engine: any Engine
    @Environment(\.dismiss) private var dismiss
    @State private var reference = ""
    @State private var progress: PullProgress?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Caption("Pull an image")
            HStack(spacing: 8) {
                TextField("postgres:17-alpine", text: $reference)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(13))
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(fieldFocused ? Theme.accent : Theme.border))
                    .focused($fieldFocused)
                    .onSubmit(pull)
                    .disabled(progress != nil)
                    .accessibilityLabel("Image reference")
            }
            if let progress {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(progress.layers) { layer in
                        HStack(spacing: 10) {
                            Text(layer.id).font(Theme.mono(11)).foregroundStyle(Tone.muted)
                            Meter(fraction: Double(layer.done) / Double(layer.size), fill: Theme.accent)
                            Text(layer.done >= layer.size ? "done" : "\(Format.bytes(layer.done)) / \(Format.bytes(layer.size))")
                                .font(Theme.mono(11))
                                .foregroundStyle(layer.done >= layer.size ? Theme.text : Theme.faint)
                                .monospacedDigit()
                                .frame(width: 150, alignment: .trailing)
                        }
                    }
                }
                if let failure = progress.failure {
                    Text(failure)
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.accent)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if progress.isDone {
                    Text("Pulled \(progress.reference)").font(Theme.mono(12, .bold))
                }
            }
            HStack {
                Spacer()
                Button(progress?.finished == true ? "Done" : "Cancel") { dismiss() }
                    .buttonStyle(FlatButtonStyle())
                    .keyboardShortcut(.cancelAction)
                if progress == nil {
                    Button("Pull", action: pull)
                        .buttonStyle(FlatButtonStyle(kind: .primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(reference.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(Theme.background)
        .onAppear { fieldFocused = true }
    }

    private func pull() {
        let name = reference.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, progress == nil else { return }
        let reference = name.contains(":") ? name : name + ":latest"
        Task {
            for await update in engine.pull(reference) { progress = update }
        }
    }
}
