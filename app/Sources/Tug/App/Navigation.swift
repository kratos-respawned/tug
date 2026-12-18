import AppKit
import Observation

enum Pane: String, CaseIterable, Identifiable {
    case containers, images, volumes, networks, machines, vms, android, settings

    var id: Self { self }

    var title: String { self == .vms ? "VMs" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .containers: "shippingbox"
        case .images: "square.stack.3d.up"
        case .volumes: "externaldrive"
        case .networks: "point.3.connected.trianglepath.dotted"
        case .machines: "terminal"
        case .vms: "macwindow"
        case .android: "smartphone"
        case .settings: "gearshape"
        }
    }

    static let lists: [Pane] = [.containers, .images, .volumes, .networks, .machines, .vms, .android]
}

@Observable
final class Navigation {
    var pane: Pane? = .containers
    var containerSelection: Set<String> = []
    private(set) var findRequests = 0
    private(set) var note: Note?

    struct Note: Equatable {
        let id = UUID()
        let text: String
    }

    func findInLogs() {
        pane = .containers
        findRequests += 1
    }

    func show(_ text: String) {
        let note = Note(text: text)
        self.note = note
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if self.note == note { self.note = nil }
        }
    }

    func copy(_ text: String, saying message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show(message)
    }
}
