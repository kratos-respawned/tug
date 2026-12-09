import AppKit
import QuartzCore

final class PictureView: NSView {
    private let renderer = Renderer()
    private let metalLayer = CAMetalLayer()
    private var framesShown = 0
    private var uploadSeconds = 0.0
    private var lastFrame: Frame?
    private var pressedModifiers: Set<UInt16> = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        renderer.configure(metalLayer)
        layer = metalLayer
        DisplayBackend.screen.onFrame = { [weak self] in self?.showNextFrame() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.report() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { true }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        metalLayer.drawableSize = CGSize(width: size.width * 2, height: size.height * 2)
        renderer.draw(into: metalLayer)
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func showNextFrame() {
        guard let frame = DisplayBackend.screen.take() else { return }
        let start = CACurrentMediaTime()
        renderer.upload(frame)
        lastFrame = frame
        uploadSeconds += CACurrentMediaTime() - start
        renderer.draw(into: metalLayer)
        framesShown += 1
    }

    private func report() {
        if let sound = Sound.takeReport() { log(sound) }
        guard framesShown > 0 else { return }
        log(String(format: "frames %d, copy+upload %.2f ms, %@", framesShown, uploadSeconds * 1000 / Double(framesShown),
                   lastFrame.map(Self.middle) ?? ""))
        framesShown = 0
        uploadSeconds = 0
    }

    private static func middle(_ frame: Frame) -> String {
        let row = frame.pixels.advanced(by: frame.height / 2 * frame.bytesPerRow).assumingMemoryBound(to: UInt8.self)
        let lit = (0..<frame.bytesPerRow).filter { row[$0] != 0 }.count
        let center = row + frame.width / 2 * 4
        let corner = frame.pixels.advanced(by: 16 * frame.bytesPerRow + 16 * 4).assumingMemoryBound(to: UInt8.self)
        return String(format: "middle row %d bytes lit, centre %02x%02x%02x%02x, corner %02x%02x%02x%02x", lit,
                      center[0], center[1], center[2], center[3], corner[0], corner[1], corner[2], corner[3])
    }

    override func keyDown(with event: NSEvent) { key(event.keyCode, down: true, repeated: event.isARepeat) }
    override func keyUp(with event: NSEvent) { key(event.keyCode, down: false, repeated: false) }

    override func flagsChanged(with event: NSEvent) {
        let down = !pressedModifiers.contains(event.keyCode)
        if down { pressedModifiers.insert(event.keyCode) } else { pressedModifiers.remove(event.keyCode) }
        key(event.keyCode, down: down, repeated: false)
    }

    private func key(_ macCode: UInt16, down: Bool, repeated: Bool) {
        guard let code = Keymap.linuxCodes[macCode] else { return }
        InputDevice.keyboard.send([(Linux.EV_KEY, code, repeated ? 2 : (down ? 1 : 0))])
    }

    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }
    override func otherMouseDragged(with event: NSEvent) { move(event) }
    override func mouseDown(with event: NSEvent) { button(Linux.BTN_LEFT, event, down: true) }
    override func mouseUp(with event: NSEvent) { button(Linux.BTN_LEFT, event, down: false) }
    override func rightMouseDown(with event: NSEvent) { button(Linux.BTN_RIGHT, event, down: true) }
    override func rightMouseUp(with event: NSEvent) { button(Linux.BTN_RIGHT, event, down: false) }
    override func otherMouseDown(with event: NSEvent) { button(Linux.BTN_MIDDLE, event, down: true) }
    override func otherMouseUp(with event: NSEvent) { button(Linux.BTN_MIDDLE, event, down: false) }

    override func scrollWheel(with event: NSEvent) {
        let vertical = Int32(event.scrollingDeltaY.rounded()), horizontal = Int32(event.scrollingDeltaX.rounded())
        var events: [(UInt16, UInt16, Int32)] = []
        if vertical != 0 { events.append((Linux.EV_REL, Linux.REL_WHEEL, vertical.signum())) }
        if horizontal != 0 { events.append((Linux.EV_REL, Linux.REL_HWHEEL, -horizontal.signum())) }
        if !events.isEmpty { InputDevice.pointer.send(events) }
    }

    private var unsentMotion = CGPoint.zero

    private func move(_ event: NSEvent) {
        guard InputDevice.relativePointer else { return InputDevice.pointer.send(position(event)) }
        let picture = Renderer.fit(renderer.pictureSize ?? bounds.size, in: bounds.size)
        let scale = (renderer.pictureSize?.width ?? bounds.width) / picture.width
        unsentMotion.x += event.deltaX * scale
        unsentMotion.y += event.deltaY * scale
        let dx = Int32(unsentMotion.x.rounded(.towardZero)), dy = Int32(unsentMotion.y.rounded(.towardZero))
        guard dx != 0 || dy != 0 else { return }
        unsentMotion.x -= CGFloat(dx)
        unsentMotion.y -= CGFloat(dy)
        InputDevice.pointer.send([(Linux.EV_REL, Linux.REL_X, dx), (Linux.EV_REL, Linux.REL_Y, dy)])
    }

    private func button(_ code: UInt16, _ event: NSEvent, down: Bool) {
        let place = InputDevice.relativePointer ? [] : position(event)
        InputDevice.pointer.send(place + [(Linux.EV_KEY, code, down ? 1 : 0)])
    }

    private func position(_ event: NSEvent) -> [(UInt16, UInt16, Int32)] {
        let point = convert(event.locationInWindow, from: nil)
        let picture = Renderer.fit(renderer.pictureSize ?? bounds.size, in: bounds.size)
        func axis(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> Int32 {
            Int32((min(max((value - start) / length, 0), 1) * CGFloat(Linux.pointerMax)).rounded())
        }
        return [(Linux.EV_ABS, Linux.ABS_X, axis(point.x, picture.minX, picture.width)),
                (Linux.EV_ABS, Linux.ABS_Y, axis(picture.maxY - point.y, 0, picture.height))]
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var lastResize = Date.distantPast
    private var resizeTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments.filter { !$0.hasPrefix("-psn") }
        guard arguments.count > 1 else {
            log("usage: TugGpuSpike <vm folder>")
            exit(2)
        }
        let screen = NSScreen.main!
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false, screen: screen)
        window.title = "Tug GPU spike"
        window.contentView = PictureView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        NSApp.activate(ignoringOtherApps: true)
        log("window \(window.windowNumber)")
        Machine.start(folder: arguments[1], width: 2880, height: 1800)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowDidResize(_ notification: Notification) {
        guard window.inLiveResize else { return sendSize() }
        resizeTimer?.invalidate()
        let wait = 0.25 - Date().timeIntervalSince(lastResize)
        if wait <= 0 { return sendSize() }
        resizeTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in self?.sendSize() }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        resizeTimer?.invalidate()
        sendSize()
    }

    private func sendSize() {
        lastResize = Date()
        let size = window.contentView!.bounds.size
        Machine.resize(width: Int(size.width) * 2, height: Int(size.height) * 2)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
