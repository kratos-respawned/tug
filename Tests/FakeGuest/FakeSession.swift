import Foundation
import TugCore
import TugWire

// Plays the guest end of one session for the window host's tests. Every message from the host is printed as a line.
// Confined to its queue: the reader thread and the timers only post to it.
final class FakeSession: @unchecked Sendable {
    struct Options {
        var stay = false
        var animate = false
        var animatedSize = Size(width: 1200, height: 800)
    }

    private struct Window {
        var fields: WindowFields
        var size: Size
        var shadow: Int
        var marker = 0
        var waitingForFrameDone = false
        var dirty = false
        var configured: Configure?
    }

    private let queue = DispatchQueue(label: "fake-guest")
    private let options: Options
    private let listener: Int32
    private var socket: MessageSocket?
    private var scale = 2.0
    private var windows: [UInt32: Window] = [:]
    private var popup: (id: UInt32, placement: PopupPlacement)?
    private var cursor = "default"
    private var nextSurface: UInt32 = 1
    private var animationStep = 0
    private var scriptStarted = false
    private var hostLostAt: Date?
    private var pointer = (x: 0.0, y: 0.0)
    private var scratch: [UInt32] = []
    private let copiedText = "Grüße aus Linux ✓"

    init(socketPath: String, options: Options) throws {
        self.options = options
        listener = try UnixSocket.listen(at: socketPath)
    }

    func run() -> Never {
        Thread.detachNewThread { [self] in
            while true {
                let connection = accept(listener, nil, nil)
                guard connection >= 0 else { continue }
                queue.async { self.attach(MessageSocket(connection)) }
            }
        }
        dispatchMain()
    }

    private func attach(_ connection: MessageSocket) {
        if let old = socket { send(.bye(reason: "another host attached"), on: old) }
        socket = connection
        hostLostAt = nil
        Thread.detachNewThread { [self] in
            while let message = try? connection.read() {
                queue.async { self.handle(message.header, message.payload, from: connection) }
            }
            queue.async { self.lost(connection) }
        }
    }

    private func lost(_ connection: MessageSocket) {
        close(connection.descriptor)
        guard socket?.descriptor == connection.descriptor else { return }
        socket = nil
        print("host gone, keeping the session for 30 s")
        let lostAt = Date()
        hostLostAt = lostAt
        queue.asyncAfter(deadline: .now() + 30) { [self] in
            if hostLostAt == lostAt {
                print("no host came back, ending")
                exit(0)
            }
        }
    }

    private func handle(_ header: Header, _ payload: Data, from connection: MessageSocket) {
        guard connection.descriptor == socket?.descriptor else { return }
        let message: HostMessage
        do {
            guard let known = try HostMessage.decode(type: header.type, payload: payload) else {
                return print("skipped unknown type \(header.type)")
            }
            message = known
        } catch {
            print("protocol error: \(error)")
            return send(.bye(reason: "protocol error"))
        }
        print("\(header.surface) \(message)")
        fflush(stdout)
        let surface = header.surface
        switch message {
        case .hello(let hello):
            scale = hello.scale
            send(.hello(GuestHello(session: hello.session, name: "Fake", appId: "dev.tug.fake")))
            scriptStarted ? replay() : startScript()
        case .configure(let configure):
            guard var window = windows[surface] else { return }
            window.configured = configure
            if configure.width > 0 && configure.height > 0 { window.size = Size(width: configure.width, height: configure.height) }
            windows[surface] = window
            sendWholeFrame(of: surface)
        case .frameDone:
            guard var window = windows[surface] else { return }
            window.waitingForFrameDone = false
            windows[surface] = window
            if options.animate {
                animationStep += 1
                sendWholeFrame(of: surface)
            } else if window.dirty {
                sendWholeFrame(of: surface)
            }
        case .key(let code, true):
            pressed(code, on: surface)
        case .pointerButton(272, true):
            clicked(on: surface)
        case .close:
            remove(surface)
        case .popupDismiss:
            if popup?.id == surface { removePopup() }
        case .output(let output):
            scale = output.scale
        case .clipboard(.offer(let types)):
            if types.contains(ClipboardMessage.textType) { send(.clipboard(.request(ClipboardMessage.textType))) }
        case .clipboard(.request(let type)):
            send(.clipboard(.data(type: type, bytes: Data(copiedText.utf8))))
        case .clipboard(.data(_, let bytes)):
            print("pasted: \(String(decoding: bytes, as: UTF8.self))")
        case .pointerMotion(let x, let y):
            pointer = (x, y)
        default:
            break
        }
    }

    private func startScript() {
        scriptStarted = true
        guard !options.animate else {
            let size = options.animatedSize
            return addToplevel(title: "Fake animation", size: size, decoration: .server)
        }
        let steps: [@Sendable () -> Void] = [
            { self.addToplevel(title: "Fake app", size: Size(width: 360, height: 240), decoration: .server) },
            { self.moveMarker(on: 1) },
            { self.retitle(1, "Fake app — edited") },
            { self.setCursor("text") },
            { self.openPopup(on: 1) },
            { self.send(.clipboard(.offer(ClipboardMessage.textTypes))) },
            { self.addToplevel(title: "Fake header bar", size: Size(width: 300, height: 200), decoration: .client) },
        ]
        let ending: [@Sendable () -> Void] = options.stay ? [] : [
            { self.removePopup() },
            { self.remove(3) },
            { self.remove(1) },
        ]
        for (index, step) in (steps + ending).enumerated() {
            queue.asyncAfter(deadline: .now() + 0.6 * Double(index)) { step() }
        }
    }

    private func replay() {
        for (id, window) in windows.sorted(by: { $0.key < $1.key }) {
            send(.toplevel(window.fields), surface: id)
        }
        if let popup { send(.popup(popup.placement), surface: popup.id) }
        for id in windows.keys.sorted() { sendWholeFrame(of: id) }
        if let popup { sendPopupFrame(popup.id) }
        send(.cursor(shape: cursor), surface: 1)
    }

    private func pressed(_ code: Int, on surface: UInt32) {
        switch code {
        case 59: send(.stateRequest("maximized"), surface: surface)
        case 60: send(.stateRequest("unmaximized"), surface: surface)
        case 61: send(.stateRequest("fullscreen"), surface: surface)
        case 62: send(.stateRequest("unfullscreen"), surface: surface)
        case 63: send(.stateRequest("minimized"), surface: surface)
        case 64: openPopup(on: surface)
        case 65: send(.clipboard(.offer(ClipboardMessage.textTypes)))
        case 66: retitle(surface, "Fake app — key \(windows[surface]?.marker ?? 0)")
        default: moveMarker(on: surface)
        }
    }

    // The client-decorated window has a 30 point header bar and a 16 point resize corner, as a GTK app would.
    private func clicked(on surface: UInt32) {
        if let popup, popup.id == surface {
            print("popup item \(Int(pointer.y) / 33 + 1) chosen")
            return removePopup()
        }
        guard let window = windows[surface], window.fields.decoration == .client, let geometry = window.fields.geometry else { return }
        let x = pointer.x - Double(geometry.x), y = pointer.y - Double(geometry.y)
        if x > Double(geometry.width - 16) && y > Double(geometry.height - 16) {
            send(.resizeRequest(edges: "bottom-right"), surface: surface)
        } else if y < 30 {
            send(.moveRequest, surface: surface)
        }
    }

    private func addToplevel(title: String, size: Size, decoration: WindowFields.Decoration) {
        let id = nextSurface
        nextSurface += 2
        let shadow = decoration == .client ? 16 : 0
        let fields = WindowFields(parent: 0, title: title, appId: "dev.tug.fake",
                                  geometry: Rect(x: shadow, y: shadow, width: size.width, height: size.height),
                                  minWidth: 120, minHeight: 80, maxWidth: 0, maxHeight: 0, decoration: decoration, states: [])
        windows[id] = Window(fields: fields, size: size, shadow: shadow)
        send(.toplevel(fields), surface: id)
        sendWholeFrame(of: id)
    }

    private func retitle(_ id: UInt32, _ title: String) {
        windows[id]?.fields.title = title
        send(.update(WindowFields(title: title)), surface: id)
    }

    private func setCursor(_ shape: String) {
        cursor = shape
        send(.cursor(shape: shape), surface: 1)
    }

    private func openPopup(on parent: UInt32) {
        guard popup == nil, windows[parent] != nil else { return }
        let placement = PopupPlacement(parent: parent, x: 200, y: 150, width: 160, height: 100, grab: true)
        popup = (nextSurface, placement)
        nextSurface += 1
        send(.popup(placement), surface: popup!.id)
        sendPopupFrame(popup!.id)
    }

    private func removePopup() {
        guard let popup else { return }
        self.popup = nil
        send(.remove, surface: popup.id)
    }

    private func remove(_ id: UInt32) {
        guard windows.removeValue(forKey: id) != nil else { return }
        if popup?.placement.parent == id { removePopup() }
        send(.remove, surface: id)
        if windows.isEmpty { send(.bye(reason: "exited")) }
    }

    // The marker is a 20 point red square that steps right on every key, so a key's frame damages only two small squares.
    private func moveMarker(on id: UInt32) {
        guard var window = windows[id] else { return }
        let old = markerRect(window)
        window.marker += 1
        windows[id] = window
        let new = markerRect(window)
        guard !window.waitingForFrameDone else {
            windows[id]?.dirty = true
            return
        }
        sendFrame(of: id, damage: [old, new].map { pixels($0) })
    }

    private func markerRect(_ window: Window) -> Rect {
        let columns = max(1, (window.size.width - 60) / 24)
        return Rect(x: window.shadow + 30 + window.marker % columns * 24, y: window.shadow + 30 + window.marker / columns % 4 * 24, width: 20, height: 20)
    }

    private func pixels(_ rect: Rect) -> Rect {
        Rect(x: Int(Double(rect.x) * scale), y: Int(Double(rect.y) * scale), width: Int(Double(rect.width) * scale), height: Int(Double(rect.height) * scale))
    }

    private func sendWholeFrame(of id: UInt32) {
        guard let window = windows[id] else { return }
        let buffer = bufferSize(window)
        let geometry = Rect(x: window.shadow, y: window.shadow, width: window.size.width, height: window.size.height)
        if window.fields.geometry != geometry {
            windows[id]?.fields.geometry = geometry
            send(.update(WindowFields(geometry: geometry)), surface: id)
        }
        sendFrame(of: id, damage: [Rect(x: 0, y: 0, width: buffer.width, height: buffer.height)])
    }

    private func bufferSize(_ window: Window) -> Size {
        Size(width: Int(Double(window.size.width + 2 * window.shadow) * scale), height: Int(Double(window.size.height + 2 * window.shadow) * scale))
    }

    private func sendFrame(of id: UInt32, damage: [Rect]) {
        guard let window = windows[id] else { return }
        let buffer = bufferSize(window)
        let marker = pixels(markerRect(window))
        let shadow = Int(Double(window.shadow) * scale)
        let pixels = options.animate ? bands(buffer) : paint(damage) { x, y in
            if x < shadow || y < shadow || x >= buffer.width - shadow || y >= buffer.height - shadow { return 0x3000_0000 }
            if x >= marker.x && x < marker.x + marker.width && y >= marker.y && y < marker.y + marker.height { return 0xFFE0_2020 }
            if (x - shadow) % Int(20 * self.scale) == 0 || (y - shadow) % Int(20 * self.scale) == 0 { return 0xFFB0_B0B0 }
            return y - shadow < Int(30 * self.scale) && window.shadow > 0 ? 0xFF40_4048 : 0xFFF4_F4F4
        }
        windows[id]?.waitingForFrameDone = true
        windows[id]?.dirty = false
        let frame = Frame(width: buffer.width, height: buffer.height, scale: scale, opaque: window.shadow == 0, damage: damage,
                          pixels: pixels, compress: true)
        send(.frame(frame), surface: id)
    }

    private func sendPopupFrame(_ id: UInt32) {
        guard let popup, popup.id == id else { return }
        let width = Int(Double(popup.placement.width) * scale), height = Int(Double(popup.placement.height) * scale)
        let row = Int(33 * scale)
        let pixels = paint([Rect(x: 0, y: 0, width: width, height: height)]) { _, y in
            y % row == 0 ? 0xFF80_8080 : (y / row % 2 == 0 ? 0xFFFF_FFE0 : 0xFFE0_F0FF)
        }
        let frame = Frame(width: width, height: height, scale: scale, opaque: true, damage: [Rect(x: 0, y: 0, width: width, height: height)],
                          pixels: pixels, compress: true)
        send(.frame(frame), surface: id)
    }

    // Moving stripes over the whole buffer, which compress about as well as scrolled text.
    private func bands(_ buffer: Size) -> Data {
        var data = Data(count: buffer.width * buffer.height * 4)
        data.withUnsafeMutableBytes { bytes in
            let pixels = bytes.bindMemory(to: UInt32.self)
            for y in 0..<buffer.height {
                let color: UInt32 = (y + animationStep * 8) / 32 % 2 == 0 ? 0xFF30_60A0 : 0xFFF0_F0F0
                pixels[y * buffer.width ..< (y + 1) * buffer.width].update(repeating: color)
            }
        }
        return data
    }

    // Colours are 0xAARRGGBB, which is B G R A in memory.
    private func paint(_ rects: [Rect], color: (Int, Int) -> UInt32) -> Data {
        let count = rects.reduce(0) { $0 + $1.width * $1.height }
        if scratch.count < count { scratch = [UInt32](repeating: 0, count: count) }
        var index = 0
        for rect in rects {
            for y in rect.y..<rect.y + rect.height {
                for x in rect.x..<rect.x + rect.width {
                    scratch[index] = color(x, y)
                    index += 1
                }
            }
        }
        return scratch.withUnsafeBytes { Data($0[..<(count * 4)]) }
    }

    private func send(_ message: GuestMessage, surface: UInt32 = 0) {
        guard let socket else { return }
        send(message, surface: surface, on: socket)
    }

    private func send(_ message: GuestMessage, surface: UInt32 = 0, on socket: MessageSocket) {
        _ = socket.write(message.encoded(surface: surface))
    }
}
