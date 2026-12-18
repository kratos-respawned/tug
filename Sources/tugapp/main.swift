import AppKit
import TugCore
import TugWire

// One process per Linux GUI session: tugapp --session <id> [--claim <app id>] [--debug-socket <path>], or a machine
// or Android app's launcher, whose Info.plist names the app it starts. A host with a claim shows only the windows of
// that app id, so each Android app in an instance's one session has its own Dock icon.
@MainActor
final class AppHost: NSObject, NSApplicationDelegate {
    enum Start {
        case session(String, claim: String?)
        case launch(machine: String, desktop: String)
        case android(instance: String, component: String)
    }

    private let start: Start
    private var session = ""
    private var claim: String?
    private let debugSocketPath: String?
    private let clipboard = Clipboard()
    private let measurements = Measurements()
    private var connection: SessionConnection!
    private var input: Input!
    private var windows: WindowHost!
    private var debugSocket: DebugSocket?
    private var sessionOver = false
    private var quitting = false
    private var quitAskedAt: ContinuousClock.Instant?
    private var firstWindowLogged = false

    init(start: Start, debugSocketPath: String?) {
        self.start = start
        self.debugSocketPath = debugSocketPath
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        switch start {
        case .session(let id, let claim):
            let launcherName = Bundle.main.object(forInfoDictionaryKey: AppLauncher.machineKey) == nil ? nil : Self.bundleName
            AppMenu.install(name: claim.map { launcherName ?? $0 } ?? "Linux App")
            attach(to: id, claim: claim)
        case .android(let instance, let component):
            let name = Self.bundleName ?? component
            AppMenu.install(name: name)
            Task {
                do {
                    attach(to: try await Self.open(instance: instance, component: component), claim: Self.appId(of: component))
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "\(name) did not start"
                    alert.informativeText = "\(error)"
                    alert.runModal()
                    NSApp.terminate(nil)
                }
            }
        case .launch(let machine, let desktop):
            let name = Self.bundleName ?? desktop
            AppMenu.install(name: name)
            Task {
                do {
                    attach(to: try await Self.launch(machine: machine, desktop: desktop))
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "\(name) did not start"
                    alert.informativeText = "\(error)"
                    alert.runModal()
                    NSApp.terminate(nil)
                }
            }
        }
    }

    // A stopped Tug is woken through its Docker socket, as tug does.
    private static func launch(machine: String, desktop: String) async throws -> String {
        let request = AppRequest.launch(machine: machine, desktop: desktop,
                                        x11Scale: Bundle.main.object(forInfoDictionaryKey: AppLauncher.x11ScaleKey) as? String)
        let reply: ControlReply
        do {
            reply = try await ControlClient().apps(request)
        } catch ControlError.notRunning {
            _ = try await ControlClient.wakeEngine()
            reply = try await ControlClient().apps(request)
        }
        guard let id = reply.session?.id else { throw ControlError.unreadable }
        return id
    }

    private static var bundleName: String? { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String }

    // Waydroid names each app's windows after its package.
    private static func appId(of component: String) -> String {
        "waydroid." + component.prefix { $0 != "/" }
    }

    private static func open(instance: String, component: String) async throws -> String {
        let request = AndroidRequest.open(name: instance, component: component)
        let reply: ControlReply
        do {
            reply = try await ControlClient().android(request)
        } catch ControlError.notRunning {
            _ = try await ControlClient.wakeEngine()
            reply = try await ControlClient().android(request)
        }
        guard let id = reply.session?.id else { throw ControlError.unreadable }
        return id
    }

    private func attach(to id: String, claim: String? = nil) {
        session = id
        self.claim = claim
        connection = SessionConnection(session: session, claim: claim) { [unowned self] event in handle(event) }
        let send: (HostMessage, UInt32) -> Void = { [unowned self] message, surface in connection.send(message, surface: surface) }
        clipboard.send = { send($0, 0) }
        input = Input(appKeys: (try? Settings.load())?.appKeys ?? .mac, clipboard: clipboard, measurements: measurements, send: send)
        windows = WindowHost(input: input, measurements: measurements, send: send)
        input.isAndroid = { [unowned self] surface in windows.toplevels[surface]?.fields.appId?.hasPrefix("waydroid.") == true }
        input.drops.isAndroid = input.isAndroid
        input.drops.install = { [unowned self] apks in install(apks) }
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

    // The app's launcher appears once Android has it, as after adb install; only a failure is said here.
    private func install(_ apks: [URL]) {
        let session = session
        Task {
            for apk in apks {
                do {
                    _ = try await ControlClient().android(.install(session: session, file: apk.absoluteString))
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "\(apk.lastPathComponent) was not installed"
                    alert.informativeText = "\(error)"
                    alert.runModal()
                }
            }
        }
    }

    // Quit asks every window to close, as the app's own Quit would; the app may ask to save first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let connection, !sessionOver, !windows.toplevels.isEmpty else {
            connection?.close()
            return .terminateNow
        }
        // A second Quit soon after the first ends an app that ignored it, as Force Quit would; the session's end
        // then quits this host. Later, a Quit asks again, as the app may have been answered with Cancel.
        if let asked = quitAskedAt, .now - asked < .seconds(10) {
            let request = AppRequest.stop(session)
            Task { _ = try? await ControlClient().apps(request) }
            return .terminateCancel
        }
        quitting = true
        quitAskedAt = .now
        for id in windows.toplevels.keys { connection.send(.close, surface: id) }
        return .terminateCancel
    }

    private func handle(_ event: SessionConnection.Event) {
        switch event {
        case .hello(let hello):
            windows.removeAll()
            if claim == nil { AppMenu.rename(hello.name) }
        case .picture(let picture, let surface, let shown):
            windows.show(picture, surface: surface)
            shown()
            if !firstWindowLogged {
                firstWindowLogged = true
                log("first window \(launchedAt.duration(to: .now)) after launch")
            }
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

let launchedAt = ContinuousClock.now
let arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
}
let start: AppHost.Start
if let session = option("--session") {
    start = .session(session, claim: option("--claim"))
} else if let instance = Bundle.main.object(forInfoDictionaryKey: AppLauncher.machineKey) as? String,
          let component = Bundle.main.object(forInfoDictionaryKey: AppLauncher.desktopKey) as? String,
          Bundle.main.object(forInfoDictionaryKey: AppLauncher.androidKey) as? Bool == true {
    start = .android(instance: instance, component: component)
} else if let machine = Bundle.main.object(forInfoDictionaryKey: AppLauncher.machineKey) as? String,
          let desktop = Bundle.main.object(forInfoDictionaryKey: AppLauncher.desktopKey) as? String {
    start = .launch(machine: machine, desktop: desktop)
} else {
    FileHandle.standardError.write(Data("usage: tugapp --session <id> [--claim <app id>] [--debug-socket <path>]\n".utf8))
    exit(2)
}
let host = AppHost(start: start, debugSocketPath: option("--debug-socket"))
NSApplication.shared.delegate = host
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.run()
