import AppKit
import SwiftUI
import TugCore
import UniformTypeIdentifiers

struct NewVMSheet: View {
    let engine: any Engine
    let created: (VirtualMachine.ID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var source = Source.file
    @State private var iso: URL?
    @State private var address = ""
    @State private var sha256 = ""
    @State private var cpus: Int
    @State private var memoryMiB: Int
    @State private var diskGiB = Int(VMLimits.defaultDiskBytes >> 30)
    @FocusState private var focus: Field?

    private enum Source: String, CaseIterable { case file = "ISO File", web = "Web Address" }
    private enum Field { case name, address, sha256 }
    private static let diskSizes = [16, 32, 64, 128, 256, 512, 1_024]

    init(engine: any Engine, created: @escaping (VirtualMachine.ID) -> Void) {
        self.engine = engine
        self.created = created
        _cpus = State(initialValue: engine.vmLimits.defaultCPUs)
        _memoryMiB = State(initialValue: engine.vmLimits.defaultMemoryMiB)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Caption("New desktop VM")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    label("Name")
                    TextField("ubuntu", text: $name)
                        .fieldBox(isFocused: focus == .name)
                        .focused($focus, equals: .name)
                        .accessibilityLabel("Name")
                }
                GridRow {
                    label("Installer")
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Installer", selection: $source) {
                            ForEach(Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        installer
                    }
                }
                GridRow {
                    label("CPUs")
                    Stepper(value: $cpus, in: engine.vmLimits.cpus) {
                        HStack(spacing: 8) {
                            Text(String(cpus)).font(Theme.mono(12)).monospacedDigit().frame(width: 24, alignment: .trailing)
                            Text("of \(engine.vmLimits.cpus.upperBound)").font(Theme.mono(11)).foregroundStyle(Tone.faint)
                        }
                    }
                    .accessibilityLabel("CPUs")
                }
                GridRow {
                    label("Memory")
                    VStack(alignment: .leading, spacing: 6) {
                        MemorySlider(memoryMiB: $memoryMiB, limits: engine.vmLimits)
                        if engine.vmLimits.isTight(memoryMiB: memoryMiB) { TightMemoryNote(limits: engine.vmLimits) }
                    }
                }
                GridRow {
                    label("Disk")
                    HStack(spacing: 10) {
                        Picker("Disk", selection: $diskGiB) {
                            ForEach(Self.diskSizes, id: \.self) { Text(Format.bytes(Int64($0) << 30)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Text("takes space only as the guest writes").font(Theme.mono(11)).foregroundStyle(Tone.faint)
                    }
                }
            }
            if let problem, !name.isEmpty {
                Text(problem.prefix(1).uppercased() + problem.dropFirst())
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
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
        .tint(Theme.accent)
        .padding(22)
        .frame(width: 560)
        .background(Theme.background)
        .onAppear { focus = .name }
    }

    @ViewBuilder
    private var installer: some View {
        switch source {
        case .file:
            HStack(spacing: 10) {
                Button("Choose…", action: chooseISO).buttonStyle(FlatButtonStyle())
                Text(iso?.lastPathComponent ?? "no file chosen")
                    .foregroundStyle(iso == nil ? Tone.faint : Tone.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(iso?.path ?? "")
            }
        case .web:
            VStack(alignment: .leading, spacing: 8) {
                TextField("https://releases.ubuntu.com/…/ubuntu-desktop-arm64.iso", text: $address)
                    .fieldBox(isFocused: focus == .address)
                    .focused($focus, equals: .address)
                    .accessibilityLabel("Web address of the ISO")
                TextField("SHA-256, optional", text: $sha256)
                    .fieldBox(isFocused: focus == .sha256)
                    .focused($focus, equals: .sha256)
                    .accessibilityLabel("SHA-256 of the ISO, optional")
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Theme.mono(12, .bold)).gridColumnAlignment(.trailing)
    }

    private var recipe: VMRecipe? {
        switch source {
        case .file:
            iso.map { recipe(installing: .file($0)) }
        case .web:
            if case .download(let url) = VMInstaller(address.trimmingCharacters(in: .whitespaces)) { recipe(installing: .download(url)) } else { nil }
        }
    }

    // The name and sizes are checked before the installer, which is the last thing people fill in.
    private var problem: String? {
        let checked = recipe ?? recipe(installing: .file(URL(filePath: "/")))
        if let problem = checked.problem(takenNames: Set(engine.virtualMachines.map(\.name)), limits: engine.vmLimits) { return problem }
        if isForX86 { return "this ISO is for x86 PCs: VMs run arm64 only, and machines run x86 programs through FEX" }
        guard recipe == nil else { return nil }
        return source == .file ? "choose the distribution's ISO file" : "paste a web address that starts with https://"
    }

    private var isForX86: Bool {
        let installer = (source == .file ? iso?.lastPathComponent ?? "" : address).lowercased()
        return ["amd64", "x86_64", "x86-64", "i386", "i686", "steamos"].contains { installer.contains($0) }
    }

    private func recipe(installing installer: VMInstaller) -> VMRecipe {
        let hash = sha256.trimmingCharacters(in: .whitespaces)
        return VMRecipe(name: name.trimmingCharacters(in: .whitespaces), installer: installer,
                        sha256: source == .web && !hash.isEmpty ? hash : nil, cpus: cpus, memoryMiB: memoryMiB, diskBytes: UInt64(diskGiB) << 30)
    }

    private func create() {
        guard let recipe, problem == nil else { return }
        engine.createVM(recipe)
        created(recipe.name)
        dismiss()
    }

    private func chooseISO() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "iso") ?? .diskImage]
        panel.directoryURL = URL.downloadsDirectory
        panel.prompt = "Choose"
        panel.message = "Choose the installer ISO of a Linux distribution for arm64"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        iso = url
        if name.isEmpty { name = Self.suggestedName(for: url) }
    }

    // ubuntu-26.04.1-desktop-arm64.iso becomes ubuntu-26.04.1.
    private static func suggestedName(for iso: URL) -> String {
        let words = iso.deletingPathExtension().lastPathComponent.split(separator: "-")
        return words.prefix(2).joined(separator: "-").lowercased()
    }
}
