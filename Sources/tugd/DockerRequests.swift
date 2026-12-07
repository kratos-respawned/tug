import Foundation

// Reads a Docker client's requests on their way to the VM, and answers a container create itself
// when it binds a Mac folder the VM cannot see. Once a connection is upgraded or sends a chunked body,
// the rest passes unread.
final class DockerRequests {
    private let client: Int32
    private var unread: [UInt8] = []
    private var ready: [UInt8] = []
    private var bodyLeft = 0
    private var watching = true

    init(client: Int32) {
        self.client = client
    }

    func read(_ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        if ready.isEmpty && watching && bodyLeft == 0 {
            guard nextRequest() else { return 0 }
        }
        if !ready.isEmpty {
            let size = min(count, ready.count)
            ready.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress!, byteCount: size) }
            ready.removeFirst(size)
            return size
        }
        let got = take(buffer, watching ? min(count, bodyLeft) : count)
        if watching && got > 0 { bodyLeft -= got }
        return got
    }

    // False when the request was answered here and the connection should end.
    private func nextRequest() -> Bool {
        let marker = Array("\r\n\r\n".utf8)
        var headEnd: Int?
        while headEnd == nil {
            headEnd = unread.firstRange(of: marker)?.upperBound
            if headEnd == nil && (unread.count > 65536 || !fill()) {
                watching = false
                return true
            }
        }
        let head = Array(unread[..<headEnd!])
        unread.removeFirst(head.count)
        ready = head

        let lines = String(decoding: head, as: UTF8.self).lowercased().components(separatedBy: "\r\n")
        let words = lines[0].split(separator: " ")
        let path = words.count > 1 ? String(words[1].split(separator: "?").first ?? "") : ""
        let headers = Dictionary(lines.dropFirst().compactMap { line -> (String, String)? in
            let parts = line.split(separator: ":", maxSplits: 1)
            return parts.count == 2 ? (String(parts[0]), parts[1].trimmingCharacters(in: .whitespaces)) : nil
        }, uniquingKeysWith: { first, _ in first })
        let length = headers["content-length"].flatMap { Int($0) } ?? 0

        if headers["upgrade"] != nil || headers["transfer-encoding"] != nil || path.hasSuffix("/attach")
            || (path.contains("/exec/") && path.hasSuffix("/start")) {
            watching = false
            return true
        }
        bodyLeft = length
        guard words.first == "post", path.hasSuffix("/containers/create"), length <= 1 << 20 else { return true }

        while unread.count < length && fill() {}
        let body = Array(unread.prefix(length))
        if let source = SharedFolders.unsharedSource(inCreate: Data(body)) {
            refuse(SharedFolders.refusal(for: source))
            return false
        }
        unread.removeFirst(body.count)
        ready += body
        bodyLeft -= body.count
        return true
    }

    private func refuse(_ message: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let body = (try? encoder.encode(["message": message])) ?? Data()
        let reply = Data("HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
        _ = reply.withUnsafeBytes { Relay.writeAll(client, $0) }
        ready = []
    }

    private func fill() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let got = chunk.withUnsafeMutableBytes { readClient($0.baseAddress!, $0.count) }
        guard got > 0 else { return false }
        unread += chunk[..<got]
        return true
    }

    private func take(_ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        guard unread.isEmpty else {
            let size = min(count, unread.count)
            unread.withUnsafeBytes { buffer.copyMemory(from: $0.baseAddress!, byteCount: size) }
            unread.removeFirst(size)
            return size
        }
        return readClient(buffer, count)
    }

    private func readClient(_ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
        while true {
            let got = Darwin.read(client, buffer, count)
            if got < 0 && errno == EINTR { continue }
            return got
        }
    }
}
