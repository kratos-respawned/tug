import Foundation

enum StubLogs {
    private static let crash = [
        "> worker-smoke@1.0.0 start",
        "> node worker.js",
        "connecting to amqp://host.docker.internal:5673",
        "Error: connect ECONNREFUSED 192.168.205.1:5673",
        "    at TCPConnectWrapper.afterConnect [as oncomplete] (node:net:1607:16)",
        "Node.js v20.18.0",
    ]

    static func lines(for container: Container, count: Int, from firstID: Int, ending end: Date,
                      spacing: TimeInterval, pool: [String]? = nil, random: inout SeededRandom) -> [LogLine] {
        let workload = Workload(image: container.image)
        return (0..<count).map { index in
            let time = end.addingTimeInterval(-Double(count - 1 - index) * spacing + container.clock.offset)
            if container.state == .restarting {
                let text = crash[(firstID + index) % crash.count]
                return LogLine(id: firstID + index, time: time, text: text, isError: text.hasPrefix("Error") || text.hasPrefix("    at"))
            }
            if let pool {
                let text = pool[(firstID + index) % pool.count]
                return LogLine(id: firstID + index, time: time, text: text, isError: text.contains("ERROR"))
            }
            let line = workload.line(&random)
            return LogLine(id: firstID + index, time: time, text: line.text, isError: line.isError)
        }
    }
}
