import AppKit
import TugCore
import TugWire

// One process per Linux GUI session: tugapp --session <id> [--debug-socket <path>]
@MainActor
final class AppHost: NSObject, NSApplicationDelegate {
    private let session: String
    private let debugSocketPath: String?
    private let clipboard = Clipboard()
    private let measurements = Measurements()
    private var connection: SessionConnection!
    private var input: Input!
    private var windows: WindowHost!
    private var debugSocket: DebugSocket?
    private var sessionOver = false
    private var quitting = false

    init(session: String, debugSocketPath: String?) {
        self.session = session
        self.debugSocketPath = debugSocketPath
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppMenu.install(name: "Linux App")
        connection = SessionConnection(session: session) { [unowned self] event in handle(event) }
        let send: (HostMessage, UInt32) -> Void = { [unowned self] message, surface in connection.send(message, surface: surface) }
        clipboard.send = { send($0, 0) }
        input = Input(appKeys: (try? Settings.load())?.appKeys ?? .mac, clipboard: clipboard, measurements: measurements, send: send)
        windows = WindowHost(input: input, measurements: measurements, send: send)
        input.method.view = { [unowned self] surface in windows.window(of: surface)?.contentView as? SurfaceView }
        windows.lastToplevelRemoved = { [unowned self] in if quitting { NSApp.terminate(nil) } }
        if let debugSocketPath {
            do {
                debugSocket = try DebugSocket(path: debugSocketPath, host: windows, input: input, measurements: measurements)
            } catch {
                log("no debug socket at \(debugSocketPath): \(error)")
            }
        }
        connection.connect()
    }

    // Quit asks every window to close, as the app's own Quit would; the app may ask to save first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !sessionOver, !windows.toplevels.isEmpty else {
            connection.close()
            return .terminateNow
        }
        quitting = true
        for id in windows.toplevels.keys { connection.send(.close, surface: id) }
        return .terminateCancel
    }

    private func handle(_ event: SessionConnection.Event) {
        switch event {
        case .hello(let hello):
            windows.removeAll()
            AppMenu.rename(hello.name)
        case .picture(let picture, let surface, let shown):
            windows.show(picture, surface: surface)
            shown()
        case .message(.bye(let reason), _):
            log("session \(session) ended: \(reason)")
            sessionOver = true
            NSApp.terminate(nil)
        case .message(.clipboard(let message), _):
            clipboard.handle(message)
        case .message(.textInput(let textInput), let surface):
            input.method.update(textInput, surface: surface)
        case .message(.dragStatus(let accepted), _):
            input.drops.status(accepted: accepted)
        case .message(let message, let surface):
            windows.handle(message, surface: surface)
        case .lost:
            break
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
}
guard let session = option("--session") else {
    FileHandle.standardError.write(Data("usage: tugapp --session <id> [--debug-socket <path>]\n".utf8))
    exit(2)
}
let host = AppHost(session: session, debugSocketPath: option("--debug-socket"))
NSApplication.shared.delegate = host
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.run()
