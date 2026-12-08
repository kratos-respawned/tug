import Foundation
import TugCore

enum ClockChange {
    static func run(container: String, time: String) async throws {
        try await change(time: time, target: .container(container))
    }

    static func run(project: String, time: String) async throws {
        try await change(time: time, target: .project(project))
    }

    static func run(machine: String, time: String) async throws {
        try await change(time: time, target: .machine(machine))
    }

    private static func change(time: String, target: ClockTarget) async throws {
        let changes = try await ControlClient().setClock(time, of: target)
        let now = Date()
        for clock in changes.clocks {
            print("\(clock.name)  \(ClockText.time(now, offset: clock.offsetSeconds))  (\(ClockText.offset(clock.offsetSeconds)))")
        }
        changes.notes.forEach { print($0) }
    }
}

enum ClockText {
    static func time(_ now: Date, offset: Int64) -> String {
        now.addingTimeInterval(TimeInterval(offset)).formatted(.iso8601.year().month().day().dateSeparator(.dash)
            .time(includingFractionalSeconds: false).timeSeparator(.colon)) + " UTC"
    }

    static func offset(_ seconds: Int64) -> String {
        let sign = seconds < 0 ? "-" : "+"
        let size = abs(seconds)
        for (unit, length) in [("d", Int64(86400)), ("h", 3600), ("m", 60)] where size >= length && size % length == 0 {
            return "\(sign)\(size / length)\(unit)"
        }
        return "\(sign)\(size)s"
    }
}
