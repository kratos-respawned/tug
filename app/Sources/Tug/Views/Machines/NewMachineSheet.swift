import SwiftUI

struct NewMachineSheet: View {
    let engine: any Engine
    let created: (Machine.ID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var image = MachineRecipe.Image.ubuntu
    @State private var arch = "arm64"
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Caption("New machine")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    label("Name")
                    TextField("dev", text: $name)
                        .fieldBox(isFocused: nameFocused)
                        .focused($nameFocused)
                        .accessibilityLabel("Name")
                }
                GridRow {
                    label("Image")
                    Picker("Image", selection: $image) {
                        ForEach(MachineRecipe.Image.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    label("Architecture")
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Architecture", selection: $arch) {
                            Text("arm64").tag("arm64")
                            Text("amd64").tag("amd64")
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .disabled(image.architectures.count == 1)
                        Text(arch == "amd64" ? (image == .arch ? "Arch Linux has no arm64 image. " : "") + "amd64 runs under FEX, a little slower."
                             : "Native on this Mac.")
                            .font(Theme.mono(11))
                            .foregroundStyle(Tone.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(engine.state.isUp ? "Creating takes 15 to 50 seconds." : "Creating starts the engine, then takes 15 to 50 seconds.")
                .font(Theme.mono(11))
                .foregroundStyle(Tone.muted)
            if let problem, !name.isEmpty {
                Text(problem).font(Theme.mono(11)).foregroundStyle(Theme.accent)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(FlatButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .buttonStyle(FlatButtonStyle(kind: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil)
            }
        }
        .font(Theme.mono(12))
        .padding(22)
        .frame(width: 480)
        .background(Theme.background)
        .onAppear { nameFocused = true }
        .onChange(of: image) { if !image.architectures.contains(arch) { arch = image.architectures[0] } }
    }

    private var recipe: MachineRecipe {
        MachineRecipe(name: name.trimmingCharacters(in: .whitespaces), image: image, arch: arch)
    }

    private var problem: String? {
        if engine.machines.contains(where: { $0.name == recipe.name }) { return "A machine named \(recipe.name) already exists" }
        return recipe.problem
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Theme.mono(12, .bold)).gridColumnAlignment(.trailing)
    }

    private func create() {
        guard problem == nil else { return }
        engine.createMachine(recipe)
        created(recipe.name)
        dismiss()
    }
}
