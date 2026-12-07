import Foundation

nonisolated enum ContainerClock: Hashable, Sendable {
    case followsMac
    case shifted(by: TimeInterval)
    case cannotShift

    var offset: TimeInterval { if case .shifted(let offset) = self { offset } else { 0 } }
    var isShifted: Bool { offset != 0 }
}

nonisolated enum ClockTarget: Hashable, Sendable {
    case container(Container.ID)
    case project(String)
    case machine(Machine.ID)
}

enum ClockWords {
    private static let units: [(seconds: Int, name: String, letter: String)] = [
        (86_400, "day", "d"), (3_600, "hour", "h"), (60, "minute", "m"), (1, "second", "s"),
    ]

    static func offset(_ offset: TimeInterval) -> String {
        let parts = largestTwoUnits(of: offset)
        guard !parts.isEmpty else { return "In step with the Mac" }
        let amount = parts.map { "\($0.count) \($0.name)\($0.count == 1 ? "" : "s")" }.joined(separator: " ")
        return "\(amount) \(offset < 0 ? "behind" : "ahead")"
    }

    static func short(_ offset: TimeInterval) -> String {
        let parts = largestTwoUnits(of: offset)
        guard !parts.isEmpty else { return "0" }
        return (offset < 0 ? "−" : "+") + parts.map { "\($0.count)\($0.letter)" }.joined(separator: " ")
    }

    private static func largestTwoUnits(of offset: TimeInterval) -> [(count: Int, name: String, letter: String)] {
        var left = Int(abs(offset).rounded())
        let counts = units.map { unit in
            defer { left %= unit.seconds }
            return (count: left / unit.seconds, name: unit.name, letter: unit.letter)
        }
        guard let first = counts.firstIndex(where: { $0.count > 0 }) else { return [] }
        return counts[first...].prefix(2).filter { $0.count > 0 }
    }
}
