import SwiftUI

struct VMsPane: View {
    let engine: any Engine
    let navigation: Navigation
    @State private var selection: VirtualMachine.ID?
    @State private var isCreating = false
    @State private var question: VMQuestion?

    var body: some View {
        content
            .navigationTitle("VMs")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem {
                    Button("New VM") { isCreating = true }
                        .buttonStyle(FlatButtonStyle(kind: .primary))
                        .help("Make a desktop VM from a Linux installer")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .sheet(isPresented: $isCreating) {
                NewVMSheet(engine: engine) { selection = $0 }
            }
            .confirmationDialog(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                                presenting: question) { question in
                Button(question.button, role: .destructive) { commands.answer(question) }
            } message: { question in
                Text(question.message)
            }
    }

    @ViewBuilder
    private var content: some View {
        let vms = engine.virtualMachines
        if vms.isEmpty {
            StateMessage(title: "No desktop VMs",
                         detail: "A desktop VM is a whole Linux system in a window of its own, installed from a distribution's ISO. It runs without the engine.") {
                Button("New VM") { isCreating = true }.buttonStyle(FlatButtonStyle(kind: .primary))
            }
        } else {
            SplitStack {
                VMTable(vms: vms, selection: $selection, commands: commands)
            } bottom: {
                Group {
                    if let vm = vms.first(where: { $0.id == selection }) {
                        VMDetail(vm: vm, engine: engine, commands: commands)
                    } else {
                        Text("Select a VM to open it, suspend it or change its CPUs, memory and display.")
                            .font(Theme.mono(11))
                            .foregroundStyle(Tone.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Theme.background)
            }
        }
    }

    private var commands: VMCommands {
        VMCommands(engine: engine, navigation: navigation) { question = $0 }
    }

    private var subtitle: String {
        let vms = engine.virtualMachines
        guard !vms.isEmpty else { return "" }
        return "\(vms.filter { $0.state == .running }.count) running, \(vms.count) in all"
    }
}

private struct VMTable: View {
    let vms: [VirtualMachine]
    @Binding var selection: VirtualMachine.ID?
    let commands: VMCommands

    var body: some View {
        Table(vms, selection: $selection) {
            TableColumn("Name") { vm in
                HStack(spacing: 8) {
                    StateDot(vm: vm.state)
                    Text(vm.name)
                        .foregroundStyle(vm.state == .running ? Tone.text : Tone.muted)
                        .truncationMode(.middle)
                        .help(vm.name)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(vm.name), \(vm.state.title)")
            }
            .width(min: 160, ideal: 240)
            TableColumn("State") { vm in
                Text(vm.state.title.lowercased())
                    .foregroundStyle(vm.state.isFailure ? Tone.accent : Tone.muted)
                    .monospacedDigit()
            }
            .width(min: 90, ideal: 130)
            TableColumn("CPUs") { vm in Text(String(vm.cpus)).foregroundStyle(Tone.muted).monospacedDigit() }
                .width(min: 40, ideal: 50, max: 70)
                .alignment(.trailing)
            TableColumn("Memory") { vm in Text(Format.bytes(Int64(vm.memoryMiB) << 20)).foregroundStyle(Tone.muted).monospacedDigit() }
                .width(min: 60, ideal: 80, max: 110)
                .alignment(.trailing)
            TableColumn("Disk") { vm in
                Text(vm.state.isBeingCreated ? "" : "\(Format.bytes(vm.diskUsedBytes)) of \(Format.bytes(vm.diskBytes))")
                    .foregroundStyle(Tone.muted)
                    .monospacedDigit()
            }
            .width(min: 110, ideal: 150)
        }
        .resourceTableStyle()
        .contextMenu(forSelectionType: VirtualMachine.ID.self) { ids in
            if let vm = vms.first(where: { ids.contains($0.id) }) { VMMenu(vm: vm, commands: commands) }
        } primaryAction: { ids in
            if let vm = vms.first(where: { ids.contains($0.id) }), vm.canOpen { commands.run(.open, vm) }
        }
        .onDeleteCommand {
            if let vm = vms.first(where: { $0.id == selection }), vm.canDelete { commands.run(.delete, vm) }
        }
    }
}

private struct VMMenu: View {
    let vm: VirtualMachine
    let commands: VMCommands

    var body: some View {
        if vm.state.isBeingCreated {
            Button(vm.state.isFailure ? "Dismiss" : "Cancel Download") { commands.run(.delete, vm) }
        } else {
            Button("Open") { commands.run(.open, vm) }.disabled(!vm.canOpen)
            Button("Suspend") { commands.run(.suspend, vm) }.disabled(vm.state != .running)
            Button("Shut Down") { commands.run(.shutDown, vm) }.disabled(!vm.canShutDown)
            Button("Force Stop…") { commands.run(.forceStop, vm) }.disabled(!vm.canForceStop)
            Divider()
            Button("Show in Finder") { commands.showInFinder(vm) }
            Divider()
            Button("Delete…", role: .destructive) { commands.run(.delete, vm) }.disabled(!vm.canDelete)
        }
    }
}

extension VirtualMachine {
    var canOpen: Bool { !state.isBusy && !state.isBeingCreated }
    var canShutDown: Bool { state == .running || state == .suspended }
    var canForceStop: Bool { state == .running || state == .shuttingDown }
    var canDelete: Bool { state.store == .stopped || state.store == .suspended || state.isFailure }
}

extension VMStatus {
    var isFailure: Bool { if case .failed = self { true } else { false } }
}
