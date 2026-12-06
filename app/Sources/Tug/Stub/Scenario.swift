enum Scenario: String, CaseIterable, Identifiable {
    case realStack, empty, idle, stopped, starting, crowd, failing

    var id: Self { self }

    var title: String {
        switch self {
        case .realStack: "Your Stack"
        case .empty: "Empty Engine"
        case .idle: "Engine Idle"
        case .stopped: "Engine Stopped"
        case .starting: "Engine Starting"
        case .crowd: "Many Containers"
        case .failing: "Engine Error"
        }
    }
}
