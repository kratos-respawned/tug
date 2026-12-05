import Foundation
import Testing
@testable import tugd

struct PortForwardsTests {
    let forwards = PortForwards(agent: GuestAgent())

    @Test func `a port taken on the Mac fails the way Docker reports it`() throws {
        let (taken, port) = try listenOnFreePort()
        defer { close(taken) }
        #expect(throws: PortError(description: "Bind for 127.0.0.1:\(port) failed: port is already allocated")) {
            try forwards.open(PublishedPort(transport: .tcp, address: "127.0.0.1", port: port))
        }
    }

    @Test func `closing a forward frees the port on the Mac`() async throws {
        let port = try freePort()
        let published = PublishedPort(transport: .tcp, address: "127.0.0.1", port: port)
        await forwards.close(try forwards.open(published))
        let reopened = try forwards.open(published)
        await forwards.close(reopened)
    }

    // On `docker restart` the new proxy can ask for the port before the old proxy's close arrives.
    @Test(arguments: [PublishedPort.Transport.tcp, .udp])
    func `a late close from the previous owner keeps the port open`(transport: PublishedPort.Transport) async throws {
        let published = PublishedPort(transport: transport, address: "127.0.0.1", port: try freePort())
        let old = try forwards.open(published)
        let new = try forwards.open(published)
        await forwards.close(old)
        #expect(forwards.openPorts == [published])
        await forwards.close(new)
        #expect(forwards.openPorts.isEmpty)
    }

    @Test func `IPv4 and IPv6 wildcards on the same port are separate forwards`() async throws {
        let port = try freePort()
        let v4 = try forwards.open(PublishedPort(transport: .tcp, address: "0.0.0.0", port: port))
        let v6 = try forwards.open(PublishedPort(transport: .tcp, address: "::", port: port))
        #expect(Set(forwards.openPorts.map(\.description)) == ["0.0.0.0:\(port)", "[::]:\(port)"])
        await forwards.close(v4)
        await forwards.close(v6)
    }

    @Test func `requests from tug-proxy parse, anything else is refused`() {
        #expect(PublishedPort(request: "udp ::1 5353") == PublishedPort(transport: .udp, address: "::1", port: 5353))
        #expect(PublishedPort(request: "sctp 0.0.0.0 80") == nil)
        #expect(PublishedPort(request: "tcp 0.0.0.0 70000") == nil)
    }
}

private func listenOnFreePort() throws -> (Int32, UInt16) {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(descriptor, $0, length) == 0 && listen(descriptor, 1) == 0 && getsockname(descriptor, $0, &length) == 0
        }
    }
    guard bound else { throw POSIXError(.EADDRINUSE) }
    return (descriptor, UInt16(bigEndian: address.sin_port))
}

private func freePort() throws -> UInt16 {
    let (descriptor, port) = try listenOnFreePort()
    close(descriptor)
    return port
}
