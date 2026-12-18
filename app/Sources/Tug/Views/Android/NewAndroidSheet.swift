import SwiftUI

struct NewAndroidSheet: View {
    let engine: any Engine
    let created: (AndroidInstance.ID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Caption("New Android")
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Name").font(Theme.mono(12, .bold))
                TextField("pixel", text: $name)
                    .fieldBox(isFocused: nameFocused)
                    .focused($nameFocused)
                    .accessibilityLabel("Name")
            }
            Text("A new Android keeps its own apps, data and adb port.")
                .font(Theme.mono(11))
                .foregroundStyle(Tone.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let problem, !name.isEmpty {
                Text(problem).font(Theme.mono(11)).foregroundStyle(Theme.accent)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(FlatButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Start", action: create)
                    .buttonStyle(FlatButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil)
            }
        }
        .font(Theme.mono(12))
        .padding(22)
        .frame(width: 440)
        .background(Theme.background)
        .onAppear { nameFocused = true }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private var problem: String? {
        if engine.androids.contains(where: { $0.name == trimmed }) { return "An Android named \(trimmed) already exists" }
        return AndroidAction.problem(with: trimmed)
    }

    private func create() {
        guard problem == nil else { return }
        engine.perform(AndroidAction.start, on: trimmed)
        created(trimmed)
        dismiss()
    }
}
