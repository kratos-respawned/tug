import Foundation
import Testing
@testable import tugd

// The phase 2 bug: `echo hi | docker run -i alpine cat` never finished.
struct RelayTests {
    @Test func `end of client input reaches the guest as an empty frame, and the reply still flows back`() throws {
        let (client, clientEnd) = try socketPair()
        let (guest, guestEnd) = try socketPair()
        let reusable = startRelay(client: clientEnd, guest: guestEnd)

        try send("hi\n", on: client)
        shutdown(client, SHUT_WR)
        #expect(try readFrames(from: guest) == ["hi\n"])

        try send(frame("hi\n") + frame(""), on: guest)
        #expect(try readAll(client) == "hi\n")
        #expect(reusable.wait())
    }

    @Test func `a client that hangs up mid reply leaves the guest connection in step for the next relay`() throws {
        let (client, clientEnd) = try socketPair()
        let (guest, guestEnd) = try socketPair()
        let reusable = startRelay(client: clientEnd, guest: guestEnd)

        close(client)
        #expect(try readFrames(from: guest) == [])
        let bigReply = String(repeating: "x", count: Relay.bufferSize)
        try send(frame(bigReply) + frame(bigReply) + frame(""), on: guest)
        #expect(reusable.wait())
    }

    @Test func `a guest connection that ends without its empty frame is not reused`() throws {
        let (client, clientEnd) = try socketPair()
        let (guest, guestEnd) = try socketPair()
        let reusable = startRelay(client: clientEnd, guest: guestEnd)

        try send(frame("partial"), on: guest)
        shutdown(guest, SHUT_WR)
        #expect(try readAll(client) == "partial")
        close(client)
        #expect(!reusable.wait())
    }

    @Test func `once the link has arrived both directions move to it, and a half close passes through it`() throws {
        let (client, clientEnd) = try socketPair()
        let (guest, guestEnd) = try socketPair()
        let (link, linkEnd) = try socketPair()
        let expected = ExpectedLink()
        expected.arrived(linkEnd)
        let reusable = startRelay(client: clientEnd, guest: guestEnd, link: expected)

        try send("up", on: client)
        shutdown(client, SHUT_WR)
        #expect(try readExactly(4, from: guest) == Data([0xff, 0xff, 0xff, 0xff]))
        #expect(try readAll(link) == "up")

        try send(frame("down ") + [0xff, 0xff, 0xff, 0xff], on: guest)
        try send("on the link", on: link)
        shutdown(link, SHUT_WR)
        #expect(try readAll(client) == "down on the link")
        #expect(reusable.wait())
    }

    @Test func `a create that binds an unshared Mac folder is answered with a Docker error and never reaches the VM`() throws {
        let (client, clientEnd) = try socketPair()
        let (guest, guestEnd) = try socketPair()
        let reusable = startRelay(client: clientEnd, guest: guestEnd, readingDockerRequests: true)

        let ping = "HEAD /_ping HTTP/1.1\r\nHost: api.moby.localhost\r\n\r\n"
        let body = #"{"Image":"alpine","HostConfig":{"Binds":["/private/tmp:/x"]}}"#
        let create = "POST /v1.47/containers/create HTTP/1.1\r\nHost: api.moby.localhost\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
        try send(ping + create, on: client)
        #expect(try readFrames(from: guest) == [ping])

        try send(frame(""), on: guest)
        let reply = try readAll(client)
        #expect(reply.hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
        #expect(reply.contains("bind source path /private/tmp is on the Mac outside /Users"))
        #expect(reusable.wait())
    }
}

private func startRelay(client: Int32, guest: Int32, link: ExpectedLink = ExpectedLink(), readingDockerRequests: Bool = false) -> Outcome {
    let outcome = Outcome()
    Thread.detachNewThread {
        let reading = readingDockerRequests ? DockerRequests(client: client).read : nil
        outcome.finish(Relay.guestStaysUsable(afterRelaying: client, through: guest, link: link, reading: reading))
    }
    return outcome
}

private final class Outcome: @unchecked Sendable {
    private var reusable = false
    private let done = DispatchSemaphore(value: 0)

    func finish(_ reusable: Bool) {
        self.reusable = reusable
        done.signal()
    }

    func wait() -> Bool {
        guard done.wait(timeout: .now() + 5) == .success else { return false }
        return reusable
    }
}

private func frame(_ text: String) -> [UInt8] {
    withUnsafeBytes(of: UInt32(text.utf8.count).bigEndian) { Array($0) } + Array(text.utf8)
}

private func socketPair() throws -> (Int32, Int32) {
    var ends: [Int32] = [0, 0]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw POSIXError(.EIO) }
    var on: Int32 = 1
    var patience = timeval(tv_sec: 5, tv_usec: 0)
    for end in ends {
        setsockopt(end, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(end, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
    }
    return (ends[0], ends[1])
}

private func send(_ text: String, on socket: Int32) throws {
    try send(Array(text.utf8), on: socket)
}

private func send(_ bytes: [UInt8], on socket: Int32) throws {
    var sent = 0
    while sent < bytes.count {
        let count = bytes[sent...].withUnsafeBytes { write(socket, $0.baseAddress, $0.count) }
        guard count > 0 else { throw POSIXError(.EPIPE) }
        sent += count
    }
}

private func readAll(_ socket: Int32) throws -> String {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while case let count = read(socket, &buffer, buffer.count), count > 0 { data.append(contentsOf: buffer[..<count]) }
    return String(decoding: data, as: UTF8.self)
}

private func readFrames(from socket: Int32) throws -> [String] {
    var frames: [String] = []
    while true {
        let header = try readExactly(4, from: socket)
        let length = header.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
        if length == 0 { return frames }
        frames.append(String(decoding: try readExactly(length, from: socket), as: UTF8.self))
    }
}

private func readExactly(_ count: Int, from socket: Int32) throws -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: count)
    while data.count < count {
        let got = read(socket, &buffer, count - data.count)
        guard got > 0 else { throw POSIXError(.ECONNRESET) }
        data.append(contentsOf: buffer[..<got])
    }
    return data
}
