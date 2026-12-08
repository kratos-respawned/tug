import Foundation
import TugCore

enum HelperLock {
    // Kept open for the life of the process: the lock is the sign that this VM runs.
    nonisolated(unsafe) private static var descriptor: Int32 = -1

    static func take(_ vm: DesktopVM) -> Bool {
        descriptor = open(vm.helperLock.path, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return false }
        ftruncate(descriptor, 0)
        _ = "\(getpid())".withCString { write(descriptor, $0, strlen($0)) }
        return true
    }

    static func release(_ vm: DesktopVM) {
        unlink(vm.controlSocket.path)
        ftruncate(descriptor, 0)
    }
}

@MainActor
final class VMControl {
    private let lifecycle: VMLifecycle
    private let guestTools: GuestTools
    private let show: @MainActor () -> Void
    private var source: (any DispatchSourceRead)?

    init(lifecycle: VMLifecycle, guestTools: GuestTools, show: @escaping @MainActor () -> Void) {
        self.lifecycle = lifecycle
        self.guestTools = guestTools
        self.show = show
    }

    func listen() throws {
        let listener = try UnixSocket.listen(at: lifecycle.vm.controlSocket.path)
        let source = makeAcceptSource(listener: listener) { connection in
            Task { @MainActor in await self.serve(connection) }
        }
        source.resume()
        self.source = source
    }

    private func serve(_ connection: Int32) async {
        defer { close(connection) }
        guard let line = await SocketReader(connection).line() else { return }
        var reply = VMReply()
        do {
            switch try JSONDecoder().decode(VMRequest.self, from: Data(line.utf8)) {
            case .info: break
            case .show: show()
            case .suspend:
                try await lifecycle.suspend()
                answer(reply, on: connection)
                lifecycle.end()
            case .stop(let force):
                answer(reply, on: connection)
                do { try await lifecycle.stop(force: force) } catch { log("could not stop: \(error.localizedDescription)") }
                return
            }
            reply.pid = getpid()
            reply.resumed = lifecycle.resumed
            reply.guestTools = guestTools.version
            reply.display = lifecycle.display.map { "\(Int($0.sizeInPixels.width))x\(Int($0.sizeInPixels.height))" }
        } catch {
            reply.error = error.localizedDescription
        }
        answer(reply, on: connection)
    }

    private func answer(_ reply: VMReply, on connection: Int32) {
        guard let line = try? JSONEncoder().encode(reply) + Data("\n".utf8) else { return }
        _ = line.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
    }
}
