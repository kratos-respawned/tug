import Foundation
import TugCore

enum PortRequests {
    static func serve(agent: GuestAgent, forwards: PortForwards) throws {
        let connection = try agent.portRequests()
        Task {
            let reader = SocketReader(connection)
            var leases: [Int: PortForwards.Lease] = [:]
            while let line = await reader.line() {
                let words = line.split(separator: " ", maxSplits: 2).map(String.init)
                guard words.count >= 2, let id = Int(words[1]) else { continue }
                switch words[0] {
                case "open" where words.count == 3:
                    let answer: String
                    if let port = PublishedPort(request: words[2]) {
                        answer = open(port, id: id, forwards: forwards, leases: &leases)
                    } else {
                        answer = "tug cannot publish \(words[2])"
                    }
                    let bytes = Array("\(id) \(answer)\n".utf8)
                    _ = bytes.withUnsafeBytes { Relay.writeAll(connection, $0) }
                case "close":
                    if let lease = leases.removeValue(forKey: id) {
                        await forwards.close(lease)
                        log("closed \(lease.port.transport) \(lease.port)")
                    }
                default:
                    continue
                }
            }
        }
    }

    private static func open(_ port: PublishedPort, id: Int, forwards: PortForwards, leases: inout [Int: PortForwards.Lease]) -> String {
        do {
            leases[id] = try forwards.open(port)
            log("opened \(port.transport) \(port)")
            return "ok"
        } catch {
            log("refused \(port.transport) \(port): \(error)")
            return error.description
        }
    }
}
