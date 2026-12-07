import AppKit
import TugCore
import TugWire

// Frames presented and how long a key takes to come back as a frame, for the debug socket.
@MainActor
final class Measurements {
    private var presentedAt: [ContinuousClock.Instant] = []
    private var keysWaiting: [UInt32: ContinuousClock.Instant] = [:]
    private var keyDelays: [Double] = []
    private var framesPresented = 0

    func keySent(to surface: UInt32) {
        if keysWaiting[surface] == nil { keysWaiting[surface] = .now }
    }

    func framePresented(surface: UInt32) {
        let now = ContinuousClock.now
        framesPresented += 1
        presentedAt.append(now)
        presentedAt.removeAll { now - $0 > .seconds(1) }
        if let sent = keysWaiting.removeValue(forKey: surface) { keyDelays.append((now - sent) / .milliseconds(1)) }
    }

    func reset() {
        presentedAt = []
        keysWaiting = [:]
        keyDelays = []
        framesPresented = 0
    }

    var report: [String: Any] {
        let delays = keyDelays.sorted()
        func percentile(_ fraction: Double) -> Double { delays.isEmpty ? 0 : delays[min(delays.count - 1, Int(Double(delays.count) * fraction))] }
        let now = ContinuousClock.now
        return ["framesPerSecond": presentedAt.filter { now - $0 <= .seconds(1) }.count, "framesPresented": framesPresented,
                "keyToFrame": ["count": delays.count, "median": percentile(0.5), "p95": percentile(0.95)]]
    }
}

// With --debug-socket <path>: one JSON request per line, one JSON reply per line. Tests list windows, inject input
// as the Mac would deliver it, drive windows and read the measurements, without taking the keyboard from the user.
@MainActor
final class DebugSocket {
    private let host: WindowHost
    private let input: Input
    private let measurements: Measurements

    init(path: String, host: WindowHost, input: Input, measurements: Measurements) throws {
        self.host = host
        self.input = input
        self.measurements = measurements
        let listener = try UnixSocket.listen(at: path)
        Thread.detachNewThread { [weak self] in
            while case let connection = accept(listener, nil, nil), connection >= 0 {
                let reader = SocketReader(connection)
                Task { [weak self] in
                    while let line = await reader.line() {
                        guard let self else { break }
                        let reply = await answer(line)
                        _ = (reply + "\n").utf8CString.dropLast().withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
                    }
                    close(connection)
                }
            }
        }
    }

    private func answer(_ line: String) async -> String {
        let request = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
        let reply: [String: Any]
        switch request["do"] as? String {
        case "windows": reply = ["windows": windows]
        case "stats": reply = measurements.report
        case "reset":
            measurements.reset()
            reply = ["ok": true]
        case "key": reply = key(request)
        case "click": reply = click(request)
        case "scroll": reply = scroll(request)
        case "resize": reply = await resize(request)
        case "window": reply = window(request)
        default: reply = ["error": "unknown request \(line)"]
        }
        return String(decoding: try! JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys]), as: UTF8.self)
    }

    private var windows: [[String: Any]] {
        let toplevels = host.toplevels.values.map { describe($0.window, surface: $0.id, kind: "toplevel") }
        let popups = host.popups.values.map { describe($0.panel, surface: $0.id, kind: "popup") }
        return (toplevels + popups).sorted { ($0["surface"] as! UInt32) < ($1["surface"] as! UInt32) }
    }

    private func describe(_ window: NSWindow, surface: UInt32, kind: String) -> [String: Any] {
        let content = window.contentRect(forFrameRect: window.frame)
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        return ["surface": surface, "kind": kind, "window": window.windowNumber, "title": window.title, "visible": window.isVisible,
                "key": window.isKeyWindow, "x": content.minX, "y": screenTop - content.maxY, "width": content.width,
                "height": content.height, "scale": window.backingScaleFactor, "zoomed": window.isZoomed,
                "fullScreen": window.styleMask.contains(.fullScreen), "minimized": window.isMiniaturized]
    }

    // {"do":"key","key":8,"flags":["command"]}: the modifiers go down, the key is pressed and released, the modifiers go up.
    private func key(_ request: [String: Any]) -> [String: Any] {
        guard let code = request["key"] as? Int, let surface = surface(request) else { return ["error": "key needs key and a window"] }
        let names = request["flags"] as? [String] ?? []
        let modifiers: [(name: String, code: UInt16, flag: NSEvent.ModifierFlags, device: UInt)] = [
            ("command", 0x37, .command, 0x08), ("shift", 0x38, .shift, 0x02), ("option", 0x3A, .option, 0x20), ("control", 0x3B, .control, 0x01),
        ]
        var flags = NSEvent.ModifierFlags()
        for modifier in modifiers where names.contains(modifier.name) {
            flags.insert(modifier.flag)
            flags = flags.union(NSEvent.ModifierFlags(rawValue: modifier.device))
            _ = input.press(.flagsChanged(code: modifier.code, flags: flags), on: surface)
        }
        let passed = input.press(.down(code: UInt16(code), flags: flags), on: surface)
        _ = input.press(.up(code: UInt16(code)), on: surface)
        for modifier in modifiers.reversed() where names.contains(modifier.name) {
            flags.remove(modifier.flag)
            flags = flags.subtracting(NSEvent.ModifierFlags(rawValue: modifier.device))
            _ = input.press(.flagsChanged(code: modifier.code, flags: flags), on: surface)
        }
        return ["ok": true, "keptByMac": !passed]
    }

    private func click(_ request: [String: Any]) -> [String: Any] {
        guard let surface = surface(request), let x = request["x"] as? Double, let y = request["y"] as? Double else {
            return ["error": "click needs surface, x and y"]
        }
        let button = request["button"] as? Int ?? Evdev.leftButton
        input.move(to: surface, CGPoint(x: x, y: y))
        input.click(button, pressed: true, on: surface)
        input.click(button, pressed: false, on: surface)
        return ["ok": true]
    }

    private func scroll(_ request: [String: Any]) -> [String: Any] {
        guard let surface = surface(request), let view = host.window(of: surface)?.contentView as? SurfaceView,
              let dy = request["dy"] as? Double,
              let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-dy), wheel2: 0, wheel3: 0)
        else { return ["error": "scroll needs surface and dy"] }
        event.location = CGPoint(x: view.window!.frame.midX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - view.window!.frame.midY)
        input.scroll(in: view, NSEvent(cgEvent: event)!)
        return ["ok": true]
    }

    // {"do":"resize","surface":1,"width":1600,"height":1000,"seconds":2}: the window grows one step a refresh, top-left fixed,
    // as a drag on its corner would.
    private func resize(_ request: [String: Any]) async -> [String: Any] {
        guard let surface = surface(request), let toplevel = host.toplevels[surface], let width = request["width"] as? Double,
              let height = request["height"] as? Double else { return ["error": "resize needs a toplevel, width and height"] }
        let window = toplevel.window
        let start = window.contentRect(forFrameRect: window.frame)
        let steps = max(1, Int((request["seconds"] as? Double ?? 1) * 60))
        toplevel.resizingByScript = true
        toplevel.requestConfigure()
        for step in 1...steps {
            let fraction = Double(step) / Double(steps)
            let size = CGSize(width: start.width + (width - start.width) * fraction, height: start.height + (height - start.height) * fraction)
            var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
            frame.origin = CGPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
            window.setFrame(frame, display: true)
            try? await Task.sleep(for: .milliseconds(16))
        }
        toplevel.resizingByScript = false
        toplevel.requestConfigure()
        return ["ok": true]
    }

    private func window(_ request: [String: Any]) -> [String: Any] {
        guard let surface = surface(request), let window = host.window(of: surface) else { return ["error": "no such window"] }
        switch request["action"] as? String {
        case "zoom": window.zoom(nil)
        case "minimize": window.miniaturize(nil)
        case "restore": window.deminiaturize(nil)
        case "fullscreen": window.toggleFullScreen(nil)
        case "close": window.performClose(nil)
        case "key": window.makeKeyAndOrderFront(nil)
        case "move":
            let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
            window.setFrameTopLeftPoint(CGPoint(x: request["x"] as? Double ?? 0, y: screenTop - (request["y"] as? Double ?? 0)))
        default: return ["error": "unknown window action"]
        }
        return ["ok": true]
    }

    private func surface(_ request: [String: Any]) -> UInt32? {
        if let surface = request["surface"] as? Int { return UInt32(surface) }
        return (NSApp.keyWindow?.contentView as? SurfaceView)?.surface ?? host.toplevels.keys.min()
    }
}
