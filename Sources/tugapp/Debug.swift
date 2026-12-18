import AppKit
import Carbon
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
        case "click": reply = await click(request)
        case "scroll": reply = scroll(request)
        case "swipe": reply = await swipe(request)
        case "pinch": reply = await pinch(request)
        case "ime": reply = ime(request)
        case "drag": reply = await drag(request)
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

    // {"do":"key","key":8,"flags":["command"]}: the modifiers go down, the key is pressed and released, the modifiers go up,
    // as events made the way AppKit makes them, so they take the path real keys take, input methods included.
    private func key(_ request: [String: Any]) -> [String: Any] {
        guard let code = request["key"] as? Int, let view = surface(request).flatMap(view(of:)) else { return ["error": "key needs key and a window"] }
        let names = request["flags"] as? [String] ?? []
        let modifiers: [(name: String, code: UInt16, flag: NSEvent.ModifierFlags, device: UInt)] = [
            ("command", 0x37, .command, 0x08), ("shift", 0x38, .shift, 0x02), ("option", 0x3A, .option, 0x20), ("control", 0x3B, .control, 0x01),
        ]
        var flags = NSEvent.ModifierFlags()
        func post(_ type: NSEvent.EventType, _ code: UInt16) -> Bool {
            let (characters, plain) = type == .flagsChanged ? ("", "") : Self.characters(code, flags)
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: characters,
                                         charactersIgnoringModifiers: plain, isARepeat: false, keyCode: code)!
            return input.handleKey(event, in: view)
        }
        for modifier in modifiers where names.contains(modifier.name) {
            flags.insert(modifier.flag)
            flags = flags.union(NSEvent.ModifierFlags(rawValue: modifier.device))
            _ = post(.flagsChanged, modifier.code)
        }
        let passed = post(.keyDown, UInt16(code))
        _ = post(.keyUp, UInt16(code))
        for modifier in modifiers.reversed() where names.contains(modifier.name) {
            flags.remove(modifier.flag)
            flags = flags.subtracting(NSEvent.ModifierFlags(rawValue: modifier.device))
            _ = post(.flagsChanged, modifier.code)
        }
        return ["ok": true, "keptByMac": !passed]
    }

    // What the key types under the Mac's current layout, with and without the modifiers, as AppKit's events carry it.
    private static func characters(_ code: UInt16, _ flags: NSEvent.ModifierFlags) -> (String, String) {
        if let special = functionKeys[code] { return (special, special) }
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return ("", "") }
        let layout = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue()
        func translate(_ modifiers: UInt32) -> String {
            var deadKeys: UInt32 = 0, length = 0
            var units = [UniChar](repeating: 0, count: 4)
            _ = CFDataGetBytePtr(layout).withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) {
                UCKeyTranslate($0, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                               &deadKeys, units.count, &length, &units)
            }
            return String(utf16CodeUnits: units, count: length)
        }
        var modifiers: UInt32 = 0
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey >> 8) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey >> 8) }
        return (translate(modifiers), translate(0))
    }

    private static let functionKeys: [UInt16: String] = [
        0x33: "\u{7F}", 0x75: String(UnicodeScalar(NSDeleteFunctionKey)!), 0x7B: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
        0x7C: String(UnicodeScalar(NSRightArrowFunctionKey)!), 0x7D: String(UnicodeScalar(NSDownArrowFunctionKey)!),
        0x7E: String(UnicodeScalar(NSUpArrowFunctionKey)!),
    ]

    // {"do":"click","surface":1,"x":40,"y":12,"to":[300,200]}: x and y are points from the top-left of the window as `windows`
    // lists it. The press goes to whichever of the session's windows is in front there, as a real pointer's would, and
    // with "to" the button stays down while the pointer moves there, one step a refresh.
    private func click(_ request: [String: Any]) async -> [String: Any] {
        guard let surface = surface(request), let target = host.window(of: surface), let x = request["x"] as? Double, let y = request["y"] as? Double
        else { return ["error": "click needs a window, x and y"] }
        let content = target.contentRect(forFrameRect: target.frame)
        let start = CGPoint(x: content.minX + x, y: content.maxY - y)
        let number = NSWindow.windowNumber(at: start, belowWindowWithWindowNumber: 0)
        let window = NSApp.windows.first { $0.windowNumber == number && $0.contentView is SurfaceView } ?? target
        let right = request["button"] as? Int == Evdev.rightButton
        func post(_ type: NSEvent.EventType, _ point: CGPoint) {
            let event = NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: point), modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                           eventNumber: 0, clickCount: request["count"] as? Int ?? 1, pressure: 1)!.cgEvent!
            // A made-up event says button 0 whatever its type.
            event.setIntegerValueField(.mouseEventButtonNumber, value: right ? 1 : 0)
            NSApp.postEvent(NSEvent(cgEvent: event)!, atStart: false)
        }
        post(right ? .rightMouseDown : .leftMouseDown, start)
        var end = start
        if let to = request["to"] as? [Double], to.count == 2 {
            end = CGPoint(x: content.minX + to[0], y: content.maxY - to[1])
            try? await Task.sleep(for: .milliseconds(100))
            for step in 1...30 {
                let fraction = Double(step) / 30
                post(right ? .rightMouseDragged : .leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * fraction,
                                                                             y: start.y + (end.y - start.y) * fraction))
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        post(right ? .rightMouseUp : .leftMouseUp, end)
        try? await Task.sleep(for: .milliseconds(50))
        return ["ok": true]
    }

    // {"do":"scroll","surface":1,"dy":40,"x":100,"y":80}: x and y as for click, the window's middle without them.
    private func scroll(_ request: [String: Any]) -> [String: Any] {
        guard let surface = surface(request), let window = host.window(of: surface), let view = window.contentView as? SurfaceView,
              let dy = request["dy"] as? Double,
              let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-dy), wheel2: 0, wheel3: 0)
        else { return ["error": "scroll needs surface and dy"] }
        let content = window.contentRect(forFrameRect: window.frame)
        let point = CGPoint(x: content.minX + (request["x"] as? Double ?? content.width / 2), y: content.maxY - (request["y"] as? Double ?? content.height / 2))
        event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
        input.scroll(in: view, NSEvent(cgEvent: event)!)
        return ["ok": true]
    }

    // {"do":"swipe","surface":1,"dy":-600,"steps":20,"momentum":10,"x":100,"y":80}: a two-finger trackpad scroll of dy
    // points over `steps` events 8 ms apart, with its phases, then `momentum` momentum events, as macOS sends them.
    private func swipe(_ request: [String: Any]) async -> [String: Any] {
        guard let surface = surface(request), let window = host.window(of: surface), let view = window.contentView as? SurfaceView,
              let dy = request["dy"] as? Double
        else { return ["error": "swipe needs surface and dy"] }
        let content = window.contentRect(forFrameRect: window.frame)
        let point = CGPoint(x: content.minX + (request["x"] as? Double ?? content.width / 2), y: content.maxY - (request["y"] as? Double ?? content.height / 2))
        let steps = request["steps"] as? Int ?? 20, momentum = request["momentum"] as? Int ?? 0
        func post(_ delta: Double, phase: Int64, momentumPhase: Int64) async {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta), wheel2: 0, wheel3: 0)
            else { return }
            event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: delta)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentumPhase)
            input.scroll(in: view, NSEvent(cgEvent: event)!)
            try? await Task.sleep(for: .milliseconds(8))
        }
        let step = dy / Double(steps)
        await post(0, phase: 1, momentumPhase: 0)
        for _ in 0..<steps { await post(step, phase: 2, momentumPhase: 0) }
        await post(0, phase: 4, momentumPhase: 0)
        if momentum > 0 {
            await post(step, phase: 0, momentumPhase: 1)
            for index in 1..<momentum { await post(step * Double(momentum - index) / Double(momentum), phase: 0, momentumPhase: 2) }
            await post(0, phase: 0, momentumPhase: 3)
        } else {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return ["ok": true]
    }

    // {"do":"pinch","surface":1,"scale":2,"steps":20,"x":100,"y":80}: a trackpad pinch to `scale` times the start, 16 ms a step.
    private func pinch(_ request: [String: Any]) async -> [String: Any] {
        guard let surface = surface(request), let window = host.window(of: surface), let scale = request["scale"] as? Double
        else { return ["error": "pinch needs surface and scale"] }
        let content = window.contentRect(forFrameRect: window.frame)
        input.move(to: surface, CGPoint(x: request["x"] as? Double ?? content.width / 2, y: request["y"] as? Double ?? content.height / 2))
        let steps = request["steps"] as? Int ?? 20
        let magnification = pow(scale, 1 / Double(steps)) - 1
        for _ in 0..<steps {
            input.pinch(magnification, end: false, on: surface)
            try? await Task.sleep(for: .milliseconds(16))
        }
        input.pinch(0, end: true, on: surface)
        return ["ok": true]
    }

    // {"do":"ime","marked":"かな","selected":2} or {"do":"ime","commit":"é","replace":1}: text as an input method gives it to
    // the key view, the commit taking the place of the last `replace` UTF-16 units typed, as the press-and-hold menu does.
    // The reply has where the candidate window goes, in screen points from the top-left.
    private func ime(_ request: [String: Any]) -> [String: Any] {
        guard let view = surface(request).flatMap(view(of:)) else { return ["error": "no such window"] }
        if let marked = request["marked"] as? String {
            view.setMarkedText(marked, selectedRange: NSRange(location: request["selected"] as? Int ?? marked.utf16.count, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        if let commit = request["commit"] as? String {
            let replace = request["replace"] as? Int ?? 0, cursor = view.selectedRange().location
            view.insertText(commit, replacementRange: replace > 0 ? NSRange(location: cursor - replace, length: replace)
                                                                  : NSRange(location: NSNotFound, length: 0))
        }
        let rect = view.firstRect(forCharacterRange: view.selectedRange(), actualRange: nil)
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        return ["enabled": input.method.isEnabled, "marked": view.hasMarkedText(),
                "candidates": ["x": rect.minX, "y": screenTop - rect.maxY, "width": rect.width, "height": rect.height]]
    }

    // {"do":"drag","surface":1,"files":["/Users/me/a.txt"],"path":[[100,80],[120,90]],"drop":true}, or "text" for files: a
    // drag from another app over the window along the path, in points as for click, then a drop or, with "drop" false,
    // a leave. The reply has the operation the window gave at each point.
    private func drag(_ request: [String: Any]) async -> [String: Any] {
        guard let view = surface(request).flatMap(view(of:)), let window = view.window,
              let path = request["path"] as? [[Double]], !path.isEmpty, path.allSatisfy({ $0.count == 2 })
        else { return ["error": "drag needs a window and a path"] }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        if let files = request["files"] as? [String] {
            pasteboard.writeObjects(files.map { URL(filePath: $0) as NSURL })
        } else {
            pasteboard.setString(request["text"] as? String ?? "", forType: .string)
        }
        let info = DebugDrag(pasteboard: pasteboard, window: window)
        var operations: [String] = []
        for (index, point) in path.enumerated() {
            info.draggingLocation = view.convert(CGPoint(x: point[0], y: point[1]), to: nil)
            let operation = index == 0 ? view.draggingEntered(info) : view.draggingUpdated(info)
            operations.append(operation.contains(.copy) ? "copy" : "none")
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard request["drop"] as? Bool ?? true else {
            view.draggingExited(info)
            return ["operations": operations, "dropped": false]
        }
        return ["operations": operations, "dropped": view.performDragOperation(info)]
    }

    private func view(of surface: UInt32) -> SurfaceView? {
        host.window(of: surface)?.contentView as? SurfaceView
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

// A drag from another app, as AppKit describes one to the view under it.
@MainActor
private final class DebugDrag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    var draggingLocation = NSPoint.zero
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    init(pasteboard: NSPasteboard, window: NSWindow) {
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
    }

    var draggingSourceOperationMask: NSDragOperation { [.copy, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes classArray: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
