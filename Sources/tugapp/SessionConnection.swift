import AppKit
import TugCore
import TugWire

// The host's end of a session on ~/.tug/run/gui.sock. Messages are read on a thread of their own, where frames are
// also drawn into their surface's buffers, so the main thread only swaps finished pictures in.
@MainActor
final class SessionConnection {
    enum Event {
        case hello(GuestHello)
        case message(GuestMessage, surface: UInt32)
        case picture(Picture, surface: UInt32, shown: @Sendable () -> Void)
        case lost
    }

    private let session: String
    private let claim: String?
    private let onEvent: (Event) -> Void
    private let writes = DispatchQueue(label: "gui writes")
    private var socket: MessageSocket?
    private var lostAt: ContinuousClock.Instant?

    init(session: String, claim: String?, onEvent: @escaping (Event) -> Void) {
        self.session = session
        self.claim = claim
        self.onEvent = onEvent
    }

    func connect() {
        do {
            let socket = MessageSocket(try UnixSocket.connect(to: Paths.guiSocket.path))
            self.socket = socket
            lostAt = nil
            send(.hello(HostHello(session: session, scale: Double(NSScreen.main?.backingScaleFactor ?? 2), screen: Self.screenSize,
                                  keyboard: KeyboardLayout.current, sharedFrames: Self.canMapCanvases ? true : nil, claim: claim)))
            read(socket)
        } catch {
            retry()
        }
    }

    func send(_ message: HostMessage, surface: UInt32 = 0) {
        guard let socket else { return }
        let bytes = message.encoded(surface: surface)
        writes.async { _ = socket.write(bytes) }
    }

    // The host always hangs up first; the guest only ever sends bye.
    func close() {
        guard let socket else { return }
        self.socket = nil
        writes.sync { _ = Darwin.close(socket.descriptor) }
    }

    private func retry() {
        let lostAt = lostAt ?? .now
        self.lostAt = lostAt
        guard ContinuousClock.now - lostAt < .seconds(30) else {
            log("no session \(session) to attach to")
            return NSApp.terminate(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.connect() }
    }

    private func read(_ socket: MessageSocket) {
        let session = session
        Thread.detachNewThread { [weak self] in
            var surfaces: [UInt32: SurfaceBuffers] = [:]
            var helloSeen = false
            var buffer = Data()
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            setsockopt(socket.descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            do {
                while let (header, payload) = try socket.read(into: &buffer) {
                    guard let message = try GuestMessage.decode(type: header.type, payload: payload) else { continue }
                    let surface = header.surface
                    switch message {
                    case .hello(let hello):
                        helloSeen = true
                        var forever = timeval()
                        setsockopt(socket.descriptor, SOL_SOCKET, SO_RCVTIMEO, &forever, socklen_t(MemoryLayout<timeval>.size))
                        self?.post(.hello(hello))
                    case .frame(let frame):
                        guard helloSeen, let buffers = surfaces[surface] else { continue }
                        buffers.inFlight.wait()
                        // A frame of a window that just closed can name a canvas the guest already removed.
                        guard let picture = try? buffers.draw(frame) else {
                            buffers.inFlight.signal()
                            continue
                        }
                        let inFlight = buffers.inFlight
                        self?.post(.picture(picture, surface: surface, shown: { inFlight.signal() }))
                    case .toplevel, .popup:
                        if surfaces[surface] == nil { surfaces[surface] = SurfaceBuffers(session: session, surface: surface) }
                        self?.post(.message(message, surface: surface))
                    case .remove:
                        surfaces[surface] = nil
                        self?.post(.message(message, surface: surface))
                    case .bye:
                        self?.post(.message(message, surface: surface))
                        return
                    default:
                        self?.post(.message(message, surface: surface))
                    }
                }
            } catch {
                log("session protocol error: \(error)")
            }
            self?.post(.lost)
        }
    }

    nonisolated private func post(_ event: Event) {
        let event = UncheckedEvent(event: event)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.deliver(event.event) } }
    }

    private func deliver(_ event: Event) {
        if case .lost = event {
            close()
            retry()
        }
        onEvent(event)
    }

    // tugd makes the frames folder when it shares it with the VM.
    private static var canMapCanvases: Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: Paths.frames.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    private static var screenSize: Size {
        let visible = NSScreen.main?.visibleFrame.size ?? .zero
        return Size(width: Int(visible.width), height: Int(visible.height))
    }
}

// Pictures cross from the reading thread to the main thread once, and the reading thread never touches them again.
private struct UncheckedEvent: @unchecked Sendable {
    let event: SessionConnection.Event
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("tugapp: \(message)\n".utf8))
}
