import Foundation
import TugCore

enum Daemon {
    static func ask(_ request: String) async throws -> String? {
        guard let connection = try? UnixSocket.connect(to: Paths.controlSocket.path) else { return nil }
        defer { close(connection) }
        let bytes = Array((request + "\n").utf8)
        guard write(connection, bytes, bytes.count) == bytes.count else { return nil }
        let reply = await SocketReader(connection).all().trimmingCharacters(in: .newlines)
        if reply.hasPrefix("error: ") { throw Failure(String(reply.dropFirst(7))) }
        return reply
    }
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
