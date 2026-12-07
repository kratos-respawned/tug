import Foundation
import Synchronization
import vmnet

final class Network: @unchecked Sendable {
    let guestAddress: String
    let prefixLength = 24
    let gateway: String
    let guestSocket: Int32

    private let ownSocket: Int32
    private let interface: interface_ref
    private let moverFromGuest = Mutex<(number: Int, writeBegan: ContinuousClock.Instant?, asleep: Int)>((0, nil, 0))
    private static let mostMoversAsleep = 16

    static let defaultSubnets = ["192.168.205.0", "192.168.215.0", "192.168.225.0"]
    private static let frameSize = 65536 + 14
    private static let batch = 64

    static func start(subnets: [String]) async throws -> Network {
        let macAddresses = ipv4Addresses()
        var busy: [String] = []
        for subnet in subnets {
            let base = UInt32(bigEndian: inet_addr(subnet)) & 0xffff_ff00
            if let user = macAddresses.first(where: { $0.overlaps(base) }) {
                busy.append("\(subnet)/24 (\(user.interface) has \(dotted(user.address)))")
                continue
            }
            do {
                return try await start(base: base)
            } catch NetworkError.vmnet(_, .VMNET_SHARING_SERVICE_BUSY) {
                busy.append("\(subnet)/24 (another VM network overlaps it)")
            }
        }
        throw NetworkError.noFreeSubnet(busy)
    }

    // An explicit address range, because vmnet keeps the pool subnet of a process that dies without stopping its interface.
    private static func start(base: UInt32) async throws -> Network {
        let description = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_uint64(description, vmnet_operation_mode_key, UInt64(operating_modes_t.VMNET_SHARED_MODE.rawValue))
        xpc_dictionary_set_string(description, vmnet_start_address_key, dotted(base + 1))
        xpc_dictionary_set_string(description, vmnet_end_address_key, dotted(base + 254))
        xpc_dictionary_set_string(description, vmnet_subnet_mask_key, "255.255.255.0")
        xpc_dictionary_set_bool(description, vmnet_allocate_mac_address_key, false)
        xpc_dictionary_set_bool(description, vmnet_enable_tso_key, true)
        xpc_dictionary_set_bool(description, vmnet_enable_checksum_offload_key, true)
        var started: interface_ref?
        let status = await withCheckedContinuation { continuation in
            started = vmnet_start_interface(description, .global()) { status, _ in
                continuation.resume(returning: status)
            }
            if started == nil { continuation.resume(returning: .VMNET_FAILURE) }
        }
        guard let interface = started, status == .VMNET_SUCCESS else { throw NetworkError.vmnet(dotted(base), status) }

        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &pair) == 0 else { throw POSIXError.current }
        var bufferSize: Int32 = 8 << 20
        for end in pair {
            setsockopt(end, SOL_SOCKET, SO_SNDBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(end, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
        }
        let network = Network(guestAddress: dotted(base + 2), gateway: dotted(base + 1), guestSocket: pair[0], ownSocket: pair[1], interface: interface)
        network.startMovingFrames()
        return network
    }

    // Joining a bridge another program made works, but macOS then leaves a dead vmenet interface behind when both stop.
    private static func ipv4Addresses() -> [MacAddress] {
        var found: [MacAddress] = []
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return found }
        defer { freeifaddrs(first) }
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard let address = entry.ifa_addr, let mask = entry.ifa_netmask, address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            func value(_ pointer: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            }
            found.append(MacAddress(interface: String(cString: entry.ifa_name), address: value(address), mask: value(mask)))
        }
        return found
    }

    private struct MacAddress {
        let interface: String
        let address: UInt32
        let mask: UInt32

        func overlaps(_ subnet: UInt32) -> Bool {
            let wider = mask & 0xffff_ff00
            return address & wider == subnet & wider
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            let scheduled = vmnet_stop_interface(interface, .global()) { _ in continuation.resume() }
            if scheduled != .VMNET_SUCCESS { continuation.resume() }
        }
    }

    private init(guestAddress: String, gateway: String, guestSocket: Int32, ownSocket: Int32, interface: interface_ref) {
        self.guestAddress = guestAddress
        self.gateway = gateway
        self.guestSocket = guestSocket
        self.ownSocket = ownSocket
        self.interface = interface
    }

    private func startMovingFrames() {
        let toGuest = FrameBatch(count: Self.batch, size: Self.frameSize)
        vmnet_interface_set_event_callback(interface, .VMNET_INTERFACE_PACKETS_AVAILABLE, DispatchQueue(label: "vmnet")) { [self] _, _ in
            while true {
                var count = toGuest.reset()
                guard vmnet_read(interface, toGuest.packets, &count) == .VMNET_SUCCESS, count > 0 else { return }
                for index in 0..<Int(count) {
                    send(ownSocket, toGuest.buffers[index], toGuest.packets[index].vm_pkt_size, 0)
                }
            }
        }
        startMoverFromGuest()
        Thread.detachNewThread { [self] in
            while true {
                usleep(100_000)
                let isStuck = moverFromGuest.withLock { mover in
                    guard let began = mover.writeBegan, began.duration(to: .now) > .milliseconds(100),
                          mover.asleep < Self.mostMoversAsleep
                    else { return false }
                    mover = (mover.number + 1, nil, mover.asleep + 1)
                    return true
                }
                guard isStuck else { continue }
                log("the Mac holds a frame from the VM, the next ones go around it")
                startMoverFromGuest()
            }
        }
    }

    // When the Mac runs out of network memory, vmnet_write sleeps for 15 s or more, long after the memory is back.
    // The frames behind it cannot wait that long, so another thread takes them and this one ends with its write.
    private func startMoverFromGuest() {
        let number = moverFromGuest.withLock { $0.number }
        Thread.detachNewThread { [self] in
            let fromGuest = FrameBatch(count: 1, size: Self.frameSize)
            while true {
                let length = recv(ownSocket, fromGuest.buffers[0], Self.frameSize, 0)
                if length < 0 && errno == EINTR { continue }
                guard length >= 0 else { return }
                _ = fromGuest.reset()
                fromGuest.packets[0].vm_pkt_size = length
                fromGuest.vectors[0].iov_len = length
                var count: Int32 = 1
                moverFromGuest.withLock { if $0.number == number { $0.writeBegan = .now } }
                vmnet_write(interface, fromGuest.packets, &count)
                let isReplaced = moverFromGuest.withLock { mover in
                    guard mover.number == number else {
                        mover.asleep -= 1
                        return true
                    }
                    mover.writeBegan = nil
                    return false
                }
                if isReplaced { return }
            }
        }
    }
}

private final class FrameBatch {
    let packets: UnsafeMutablePointer<vmpktdesc>
    let vectors: UnsafeMutablePointer<iovec>
    let buffers: [UnsafeMutableRawPointer]
    private let size: Int

    init(count: Int, size: Int) {
        self.size = size
        packets = .allocate(capacity: count)
        vectors = .allocate(capacity: count)
        buffers = (0..<count).map { _ in .allocate(byteCount: size, alignment: 16) }
    }

    deinit {
        packets.deallocate()
        vectors.deallocate()
        buffers.forEach { $0.deallocate() }
    }

    func reset() -> Int32 {
        for (index, buffer) in buffers.enumerated() {
            vectors[index] = iovec(iov_base: buffer, iov_len: size)
            packets[index] = vmpktdesc(vm_pkt_size: size, vm_pkt_iov: vectors + index, vm_pkt_iovcnt: 1, vm_flags: 0)
        }
        return Int32(buffers.count)
    }
}

enum NetworkError: Error, CustomStringConvertible {
    case vmnet(String, vmnet_return_t)
    case noFreeSubnet([String])

    var description: String {
        switch self {
        case .vmnet(let subnet, let status):
            "macOS refused the VM network on \(subnet)/24 (vmnet status \(status.rawValue))"
        case .noFreeSubnet(let busy):
            "no free subnet for the VM network, these are in use: \(busy.joined(separator: ", ")). "
                + "Set \"subnet\" in ~/.tug/config.json to a free one, such as \"10.123.45.0\""
        }
    }
}

private func dotted(_ address: UInt32) -> String {
    (0..<4).map { String((address >> (24 - 8 * $0)) & 0xff) }.joined(separator: ".")
}
