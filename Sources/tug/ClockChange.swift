import Foundation

enum ClockChange {
    static func run(container: String, time: String) async throws {
        try await change(time: time, target: "container \(container)")
    }

    static func run(project: String, time: String) async throws {
        try await change(time: time, target: "project \(project)")
    }

    private static func change(time: String, target: String) async throws {
        guard let reply = try await Daemon.ask("clock \(time) \(target)") else {
            throw Failure("Tug is not running")
        }
        let now = Date()
        for line in reply.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 2, let offset = Int64(parts[1]) else {
                print(line)
                continue
            }
            print("\(parts[0])  \(ClockText.time(now, offset: offset))  (\(ClockText.offset(offset)))")
        }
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
