import SwiftUI
import TugCore

struct VMDetail: View {
    let vm: VirtualMachine
    let engine: any Engine
    let commands: VMCommands

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            Group {
                if vm.state.isBeingCreated {
                    VMCreationProgress(vm: vm)
                } else {
                    VMSettingsForm(vm: vm, limits: engine.vmLimits, commands: commands).id(vm.id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StateDot(vm: vm.state)
            Text(vm.name)
                .font(Theme.mono(14, .bold))
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(vm.state.title.lowercased())
                .font(Theme.mono(11))
                .foregroundStyle(vm.state.isFailure ? Theme.accent : Theme.muted)
                .monospacedDigit()
                .fixedSize()
            Spacer(minLength: 16)
            actions.fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var actions: some View {
        if vm.state.isBeingCreated {
            Button(vm.state.isFailure ? "Dismiss" : "Cancel Download") { commands.run(.delete, vm) }
                .buttonStyle(FlatButtonStyle())
        } else {
            HStack(spacing: 6) {
                Button("Open") { commands.run(.open, vm) }
                    .buttonStyle(FlatButtonStyle(kind: .primary))
                    .disabled(!vm.canOpen)
                    .help(openHelp)
                Button("Suspend") { commands.run(.suspend, vm) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(vm.state != .running)
                    .help("Save its memory to disk and close its window")
                Button("Shut Down") { commands.run(.shutDown, vm) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(!vm.canShutDown)
                    .help(vm.state == .suspended ? "Discard the saved state" : "Ask the guest to shut down")
                IconButton("Force Stop", symbol: "bolt.slash") { commands.run(.forceStop, vm) }
                    .disabled(!vm.canForceStop)
                IconButton("Show in Finder", symbol: "folder") { commands.showInFinder(vm) }
                IconButton(vm.canDelete ? "Delete" : "Delete, once it is shut down", symbol: "trash") { commands.run(.delete, vm) }
                    .disabled(!vm.canDelete)
            }
        }
    }

    private var openHelp: String {
        switch vm.state {
        case .running: "Bring its window to the front"
        case .suspended: "Resume where it left off"
        case .crashed: "Boot it fresh; it was not shut down last time"
        default: "Start it in a window of its own"
        }
    }
}

private struct VMCreationProgress: View {
    let vm: VirtualMachine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch vm.state {
            case .downloading(let done, let total):
                Caption("Downloading the installer")
                Meter(fraction: total.map { Double(done) / Double(max($0, 1)) } ?? 0, fill: Theme.accent)
                    .frame(maxWidth: 420)
                Text(total.map { "\(Format.diskSize(done)) of \(Format.diskSize($0))" } ?? Format.diskSize(done))
                    .font(Theme.mono(11))
                    .foregroundStyle(Tone.muted)
                    .monospacedDigit()
            case .checking:
                Caption("Checking the installer's SHA-256")
            case .failed(let reason):
                Caption("The VM was not made")
                Text(reason)
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.accent)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560, alignment: .leading)
                Text("Nothing was kept. Make it again with New VM.")
                    .font(Theme.mono(11))
                    .foregroundStyle(Tone.faint)
            default:
                EmptyView()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct VMSettingsForm: View {
    let vm: VirtualMachine
    let limits: VMLimits
    let commands: VMCommands
    @State private var draft: VMChoices

    init(vm: VirtualMachine, limits: VMLimits, commands: VMCommands) {
        self.vm = vm
        self.limits = limits
        self.commands = commands
        _draft = State(initialValue: vm.choices)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                SettingGroup("Settings") {
                    SettingRow("CPUs", detail: "Up to the \(limits.cpus.upperBound) cores of this Mac") {
                        Stepper(value: $draft.cpus, in: limits.cpus) {
                            Text(String(draft.cpus)).font(Theme.mono(12)).monospacedDigit().frame(width: 24, alignment: .trailing)
                        }
                        .accessibilityLabel("CPUs")
                    }
                    SettingRow("Memory", detail: "Up to three quarters of this Mac's \(limits.macMemoryMiB >> 10) GB") {
                        MemorySlider(memoryMiB: $draft.memoryMiB, limits: limits)
                    }
                    SettingRow("Display", detail: "Smooth scales the guest up and takes about half the CPU") {
                        Picker("Display", selection: $draft.sharp) {
                            Text("Sharp").tag(true)
                            Text("Smooth").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                .disabled(!isEditable)
                VStack(alignment: .leading, spacing: 8) {
                    if limits.isTight(memoryMiB: draft.memoryMiB) && isEditable { TightMemoryNote(limits: limits) }
                    Text(rule)
                        .font(Theme.mono(11))
                        .foregroundStyle(isEditable ? Tone.faint : Tone.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if isEditable { applyBar }
                }
                .padding(.top, -18)
                SettingGroup("Disk", footnote: "Growing the disk is not offered: the guest's partition would need resizing by hand.") {
                    SettingRow("Used", detail: "Sparse: it takes space on the Mac only as the guest writes") {
                        Text("\(Format.bytes(vm.diskUsedBytes)) of \(Format.bytes(vm.diskBytes))")
                            .font(Theme.mono(12))
                            .monospacedDigit()
                    }
                    if let installer = vm.installer {
                        SettingRow("Installer", detail: "Attached until the system is installed on the disk") {
                            Text((installer as NSString).lastPathComponent)
                                .font(Theme.mono(12))
                                .foregroundStyle(Tone.muted)
                                .truncationMode(.middle)
                                .help(installer)
                        }
                    }
                    SettingRow("Folder", detail: (vm.folder.path as NSString).abbreviatingWithTildeInPath) {
                        Button("Show in Finder") { commands.showInFinder(vm) }.buttonStyle(FlatButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(Theme.accent)
        .onChange(of: vm.choices) { old, new in
            if draft == old { draft = new }
        }
    }

    private var isEditable: Bool { vm.state.store == .stopped || vm.state.store == .suspended }

    private var verdict: VMChangeVerdict {
        vm.choices.verdict(on: draft, of: vm.name, state: vm.state.store ?? .running, limits: limits)
    }

    private var rule: String {
        switch vm.state.store {
        case .running: "\(vm.name) is running, so these cannot change now. Shut it down first; its display also switches in the window's View menu."
        case .suspended: "\(vm.name) is suspended. New CPUs or memory discard its saved state; the display keeps it."
        default: vm.state == .deleting ? "" : "Used from the next time \(vm.name) opens."
        }
    }

    private var applyBar: some View {
        HStack(spacing: 10) {
            if case .refused(let reason) = verdict {
                Text(reason).font(Theme.mono(11)).foregroundStyle(Theme.accent)
            }
            Spacer()
            Button("Revert") { draft = vm.choices }
                .buttonStyle(FlatButtonStyle())
            Button(verdict == .discardsSavedState ? "Apply…" : "Apply") { commands.change(vm, to: draft) }
                .buttonStyle(FlatButtonStyle(kind: .primary))
                .disabled(verdict != .allowed && verdict != .discardsSavedState)
        }
        .disabled(draft == vm.choices)
    }
}

struct MemorySlider: View {
    @Binding var memoryMiB: Int
    let limits: VMLimits

    var body: some View {
        HStack(spacing: 10) {
            Slider(value: Binding(get: { Double(memoryMiB >> 10) }, set: { memoryMiB = Int($0) << 10 }),
                   in: Double(limits.memoryMiB.lowerBound >> 10)...Double(limits.memoryMiB.upperBound >> 10), step: 1)
                .frame(width: 180)
                .accessibilityLabel("Memory")
                .accessibilityValue(Format.bytes(Int64(memoryMiB) << 20))
            Text(Format.bytes(Int64(memoryMiB) << 20))
                .font(Theme.mono(12))
                .foregroundStyle(limits.isTight(memoryMiB: memoryMiB) ? Theme.accent : Theme.text)
                .monospacedDigit()
                .frame(width: 52, alignment: .trailing)
        }
    }
}

struct TightMemoryNote: View {
    let limits: VMLimits

    var body: some View {
        Text("More than half of this Mac's \(limits.macMemoryMiB >> 10) GB: macOS may slow down while the guest uses it all.")
            .font(Theme.mono(11))
            .foregroundStyle(Theme.accent)
    }
}
