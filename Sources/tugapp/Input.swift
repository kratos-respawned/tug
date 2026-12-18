import AppKit
import TugCore
import TugWire

// Pointer, scroll and keyboard from the Mac to the guest, in surface-local points and evdev codes.
@MainActor
final class Input {
    let cursors = Cursors()
    let method: InputMethod
    let drops: Drops
    // Android apps have no Ctrl+W of their own, so there Cmd+W stays with the Mac and closes the window.
    var isAndroid: (UInt32) -> Bool = { _ in false }
    private let send: (HostMessage, UInt32) -> Void
    private let clipboard: Clipboard
    private let measurements: Measurements
    private var keys: KeyTranslator
    private var pointerSurface: UInt32?
    private var lastPointer: (surface: UInt32, point: CGPoint)?
    private var buttonsHeld = 0
    private var scrollStopPending = false
    private(set) var lastPress: NSEvent?
    private(set) var isLeftButtonHeld = false

    init(appKeys: Settings.AppKeys, clipboard: Clipboard, measurements: Measurements, send: @escaping (HostMessage, UInt32) -> Void) {
        self.send = send
        self.clipboard = clipboard
        self.measurements = measurements
        keys = KeyTranslator(appKeys: appKeys, isISO: KeyboardLayout.isISO)
        method = InputMethod { message, surface in
            send(message, surface)
            measurements.keySent(to: surface)
        }
        drops = Drops(send: send)
        method.pressKey = { [unowned self] event, surface in _ = press(.down(code: event.keyCode, flags: event.modifierFlags), on: surface) }
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, let view = NSApp.keyWindow?.contentView as? SurfaceView else { return event }
            return handleKey(event, in: view) ? nil : event
        }
    }

    func handleKey(_ event: NSEvent, in view: SurfaceView) -> Bool {
        if event.type == .keyDown, method.wants(event) {
            clipboard.offerMacClipboardIfChanged()
            method.handle(event, in: view)
            return true
        }
        let surface = view.surface
        let key: MacKey = switch event.type {
        case .keyDown: .down(code: event.keyCode, flags: event.modifierFlags)
        case .keyUp: .up(code: event.keyCode)
        default: .flagsChanged(code: event.keyCode, flags: event.modifierFlags)
        }
        return press(key, on: surface)
    }

    // false when the Mac keeps the key for its own menu or shortcut.
    func press(_ key: MacKey, on surface: UInt32) -> Bool {
        if case .down = key { clipboard.offerMacClipboardIfChanged() }
        guard let messages = keys.translate(key, keepingClose: isAndroid(surface)) else { return false }
        for message in messages {
            send(message, surface)
            if case .key(_, true) = message { measurements.keySent(to: surface) }
        }
        return true
    }

    func sendChord(_ codes: [Int], to surface: UInt32) {
        for message in KeyTranslator.chord(codes) { send(message, surface) }
    }

    func focusChanged(_ surface: UInt32, focused: Bool) {
        method.reset()
        if focused {
            clipboard.offerMacClipboardIfChanged()
            send(.focus(true), surface)
            send(.modifiers(keys.modifiers), surface)
        } else {
            for message in keys.releaseAll() { send(message, surface) }
            send(.focus(false), surface)
        }
    }

    func pointerMoved(in view: SurfaceView, _ event: NSEvent) {
        move(to: view.surface, view.surfacePoint(event))
    }

    func move(to surface: UInt32, _ point: CGPoint) {
        guard lastPointer?.surface != surface || lastPointer?.point != point else { return }
        pointerSurface = surface
        lastPointer = (surface, point)
        send(.pointerMotion(x: point.x, y: point.y), surface)
    }

    func pointerLeft(_ view: SurfaceView) {
        guard buttonsHeld == 0, pointerSurface == view.surface else { return }
        pointerSurface = nil
        lastPointer = nil
        send(.pointerLeave, view.surface)
    }

    func button(in view: SurfaceView, _ event: NSEvent, pressed: Bool) {
        if pressed {
            lastPress = event
            method.reset()
        }
        move(to: view.surface, view.surfacePoint(event))
        click(Self.buttons[min(event.buttonNumber, 4)], pressed: pressed, on: view.surface)
    }

    func click(_ button: Int, pressed: Bool, on surface: UInt32) {
        if button == Evdev.leftButton { isLeftButtonHeld = pressed }
        buttonsHeld += pressed ? 1 : -1
        send(.pointerButton(button: button, pressed: pressed), surface)
    }

    func scroll(in view: SurfaceView, _ event: NSEvent) {
        move(to: view.surface, view.surfacePoint(event))
        let finger = event.hasPreciseScrollingDeltas
        let momentum = !event.momentumPhase.isEmpty
        if event.momentumPhase == .began { scrollStopPending = false }
        if event.momentumPhase == .ended || event.phase == .cancelled { return stopScrolling(on: view.surface) }
        if event.phase == .ended {
            // Momentum, if any, starts with the very next event; a stop now would make the app add its own fling.
            scrollStopPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                if self?.scrollStopPending == true { self?.stopScrolling(on: view.surface) }
            }
            return
        }
        let lines = finger ? 0 : Int((-event.scrollingDeltaY * 120).rounded())
        let columns = finger ? 0 : Int((-event.scrollingDeltaX * 120).rounded())
        let dx = finger ? -event.scrollingDeltaX / view.zoom : Double(columns) / 8
        let dy = finger ? -event.scrollingDeltaY / view.zoom : Double(lines) / 8
        guard dx != 0 || dy != 0 else { return }
        send(.pointerAxis(Scroll(dx: dx, dy: dy, stepsX: columns, stepsY: lines, source: finger ? .finger : .wheel,
                                 momentum: momentum, stop: false)), view.surface)
    }

    func pinch(in view: SurfaceView, _ event: NSEvent) {
        move(to: view.surface, view.surfacePoint(event))
        let end = event.phase == .ended || event.phase == .cancelled
        pinch(end ? 0 : event.magnification, end: end, on: view.surface)
    }

    func pinch(_ magnification: Double, end: Bool, on surface: UInt32) {
        send(.pinch(magnification: magnification, end: end), surface)
    }

    private func stopScrolling(on surface: UInt32) {
        scrollStopPending = false
        send(.pointerAxis(Scroll(dx: 0, dy: 0, stepsX: 0, stepsY: 0, source: .finger, momentum: false, stop: true)), surface)
    }

    private static let buttons = [Evdev.leftButton, Evdev.rightButton, Evdev.middleButton, Evdev.backButton, Evdev.forwardButton]
}
