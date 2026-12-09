import Foundation
import vmnet

/// Tug's own VM network (tugd's Network.swift, cut down): a vmnet shared-mode interface, NAT and DHCP by macOS, with
/// frames carried to libkrun's virtio-net over a datagram socket pair. Its own subnet keeps it apart from Tug's.
final class Network {
    let guestSocket: Int32
    private let ownSocket: Int32
    private let interface: interface_ref
    private static let frameSize = 65536 + 14

    static func start(subnet: String) -> Network? {
        let base = UInt32(bigEndian: inet_addr(subnet)) & 0xffff_ff00
        let description = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_uint64(description, vmnet_operation_mode_key, UInt64(operating_modes_t.VMNET_SHARED_MODE.rawValue))
        xpc_dictionary_set_string(description, vmnet_start_address_key, dotted(base + 1))
        xpc_dictionary_set_string(description, vmnet_end_address_key, dotted(base + 254))
        xpc_dictionary_set_string(description, vmnet_subnet_mask_key, "255.255.255.0")
        xpc_dictionary_set_bool(description, vmnet_allocate_mac_address_key, false)
        xpc_dictionary_set_bool(description, vmnet_enable_tso_key, true)
        xpc_dictionary_set_bool(description, vmnet_enable_checksum_offload_key, true)
        let done = DispatchSemaphore(value: 0)
        var status = vmnet_return_t.VMNET_FAILURE
        guard let interface = vmnet_start_interface(description, .global(), { result, _ in status = result; done.signal() }) else {
            log("network: vmnet refused to start")
            return nil
        }
        done.wait()
        guard status == .VMNET_SUCCESS else {
            log("network: vmnet status \(status.rawValue) on \(subnet)")
            return nil
        }
        var pair: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &pair) == 0 else { return nil }
        var bufferSize: Int32 = 8 << 20
        for end in pair {
            setsockopt(end, SOL_SOCKET, SO_SNDBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(end, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
        }
        let network = Network(guestSocket: pair[0], ownSocket: pair[1], interface: interface)
        network.startMovingFrames()
        log("network: vmnet shared on \(subnet)/24, gateway \(dotted(base + 1))")
        return network
    }

    private init(guestSocket: Int32, ownSocket: Int32, interface: interface_ref) {
        self.guestSocket = guestSocket
        self.ownSocket = ownSocket
        self.interface = interface
    }

    func stop() {
        let done = DispatchSemaphore(value: 0)
        if vmnet_stop_interface(interface, .global(), { _ in done.signal() }) == .VMNET_SUCCESS { _ = done.wait(timeout: .now() + 2) }
    }

    private func startMovingFrames() {
        let toGuest = FrameBatch(count: 64, size: Self.frameSize)
        vmnet_interface_set_event_callback(interface, .VMNET_INTERFACE_PACKETS_AVAILABLE, DispatchQueue(label: "vmnet")) { [self] _, _ in
            while true {
                var count = toGuest.reset()
                guard vmnet_read(interface, toGuest.packets, &count) == .VMNET_SUCCESS, count > 0 else { return }
                for index in 0..<Int(count) { send(ownSocket, toGuest.buffers[index], toGuest.packets[index].vm_pkt_size, 0) }
            }
        }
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
                vmnet_write(interface, fromGuest.packets, &count)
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

    func reset() -> Int32 {
        for (index, buffer) in buffers.enumerated() {
            vectors[index] = iovec(iov_base: buffer, iov_len: size)
            packets[index] = vmpktdesc(vm_pkt_size: size, vm_pkt_iov: vectors + index, vm_pkt_iovcnt: 1, vm_flags: 0)
        }
        return Int32(buffers.count)
    }
}

private func dotted(_ address: UInt32) -> String {
    (0..<4).map { String((address >> (24 - 8 * $0)) & 0xff) }.joined(separator: ".")
}
