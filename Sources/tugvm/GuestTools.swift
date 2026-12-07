import Foundation
import TugCore
import Virtualization

struct GuestHello: Codable, Equatable {
    var version: String
}

struct GuestNotice: Codable, Equatable {
    var home: String
    var time: Int64

    static func now() -> GuestNotice {
        GuestNotice(home: URL.homeDirectory.path, time: Int64(clock_gettime_nsec_np(CLOCK_REALTIME)))
    }

    func line() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }
}

// tug-guest in the VM connects here each time the VM starts or resumes, says its version, and gets the Mac's time.
@MainActor
final class GuestTools: NSObject, VZVirtioSocketListenerDelegate {
    static let port: UInt32 = 1024
    private let listener = VZVirtioSocketListener()
    private var connection: VZVirtioSocketConnection?
    private(set) var version: String?

    static func placeInstallFolder() {
        guard let bundled = Bundle.main.resourceURL?.appending(path: "guest-tools"), FileManager.default.fileExists(atPath: bundled.path) else { return }
        let staged = Paths.home.appending(path: "guest-tools-\(getpid())")
        do {
            try FileManager.default.copyItem(at: bundled, to: staged)
            _ = try FileManager.default.replaceItemAt(Paths.guestTools, withItemAt: staged)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            log("could not put the guest tools in \(Paths.guestTools.path): \(error.localizedDescription)")
        }
    }

    func listen(in machine: VZVirtualMachine) {
        guard let device = machine.socketDevices.first as? VZVirtioSocketDevice else { return }
        listener.delegate = self
        device.setSocketListener(listener, forPort: Self.port)
    }

    nonisolated func listener(_ listener: VZVirtioSocketListener, shouldAcceptNewConnection connection: VZVirtioSocketConnection,
                              from socketDevice: VZVirtioSocketDevice) -> Bool {
        // The framework calls this on the main queue, the only place the connection is used.
        nonisolated(unsafe) let accepted = connection
        MainActor.assumeIsolated { accept(accepted) }
        return true
    }

    private func accept(_ connection: VZVirtioSocketConnection) {
        self.connection?.close()
        self.connection = connection
        version = nil
        Task { await serve(connection) }
    }

    private func serve(_ connection: VZVirtioSocketConnection) async {
        var noSignal: Int32 = 1
        setsockopt(connection.fileDescriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        let reader = SocketReader(connection.fileDescriptor)
        if let line = await reader.line(), let hello = try? JSONDecoder().decode(GuestHello.self, from: Data(line.utf8)),
           let notice = try? GuestNotice.now().line(), self.connection === connection {
            _ = notice.withUnsafeBytes { write(connection.fileDescriptor, $0.baseAddress, $0.count) }
            version = hello.version
            while await reader.line() != nil {}
        }
        guard self.connection === connection else { return }
        connection.close()
        self.connection = nil
        version = nil
    }
}
