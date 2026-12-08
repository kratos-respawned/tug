import AppKit
import TugCore

struct VMCommands {
    let engine: any Engine
    let navigation: Navigation
    let ask: (VMQuestion) -> Void

    // What loses work is asked first; the rest happens at once.
    func run(_ action: VMAction, _ vm: VirtualMachine) {
        switch action {
        case .delete where !vm.state.isBeingCreated: ask(.delete(vm))
        case .forceStop: ask(.forceStop(vm))
        case .shutDown where vm.state == .suspended: ask(.discard(vm))
        default: engine.perform(action, on: vm.id)
        }
    }

    func change(_ vm: VirtualMachine, to choices: VMChoices) {
        let verdict = vm.choices.verdict(on: choices, of: vm.name, state: vm.state.store ?? .running, limits: engine.vmLimits)
        if verdict == .discardsSavedState { return ask(.change(vm, choices)) }
        engine.change(vm.id, to: choices)
    }

    func showInFinder(_ vm: VirtualMachine) {
        guard !engine.isDemo else { return navigation.show("Demo: Finder shows \(vm.name)'s folder here") }
        NSWorkspace.shared.activateFileViewerSelecting([vm.folder])
    }

    func answer(_ question: VMQuestion) {
        switch question {
        case .delete(let vm): engine.perform(VMAction.delete, on: vm.id)
        case .forceStop(let vm): engine.perform(.forceStop, on: vm.id)
        case .discard(let vm): engine.perform(.shutDown, on: vm.id)
        case .change(let vm, let choices): engine.change(vm.id, to: choices)
        }
    }
}

enum VMQuestion: Identifiable {
    case delete(VirtualMachine)
    case forceStop(VirtualMachine)
    case discard(VirtualMachine)
    case change(VirtualMachine, VMChoices)

    var id: String { title }

    var title: String {
        switch self {
        case .delete(let vm): "Delete \(vm.name)?"
        case .forceStop(let vm): "Force stop \(vm.name)?"
        case .discard(let vm): "Shut down \(vm.name)?"
        case .change(let vm, _): "Change \(vm.name) and discard its saved state?"
        }
    }

    var message: String {
        switch self {
        case .delete(let vm):
            "Its disk is erased: the system and every file in \(vm.name) are gone for good, with its folder in \((vm.folder.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)."
        case .forceStop(let vm):
            "This cuts the power. Anything not saved inside \(vm.name) is lost. Shut Down asks the guest to close first."
        case .discard(let vm):
            "\(vm.name) is suspended. Its saved state is discarded, so anything open inside it is lost and the next open boots fresh."
        case .change(let vm, _):
            "\(vm.name) is suspended, and new CPUs or memory need a fresh boot. Anything open inside it is lost."
        }
    }

    var button: String {
        switch self {
        case .delete: "Delete"
        case .forceStop: "Force Stop"
        case .discard: "Discard Saved State"
        case .change: "Discard and Change"
        }
    }
}

extension StateDot {
    init(vm state: VMStatus) {
        look = switch state {
        case .running: .on
        case .failed: .alert
        case .suspended, .stopped, .crashed: .off
        case .opening, .suspending, .shuttingDown, .deleting, .downloading, .checking: .busy
        }
    }
}
