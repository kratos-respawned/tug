import AppKit
import QuartzCore

final class PictureView: NSView, CAMetalDisplayLinkDelegate {
    private let renderer = Renderer()
    private let metalLayer = CAMetalLayer()
    private var displayLink: CAMetalDisplayLink?
    private var needsRedraw = false
    private var framesShown = 0
    private var uploadSeconds = 0.0
    private var lastShown: CFTimeInterval?
    private var intervals: [Double] = []
    private var lastFrame: Frame?
    private var pressedKeys: Set<UInt16> = []
    let pointer = Pointer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        renderer.configure(metalLayer)
        layer = metalLayer
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.report() }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isOpaque: Bool { true }

    /// Each guest frame is shown once, at the display refresh after it arrived; the newest wins if two arrive between refreshes.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, displayLink == nil else { return }
        let link = CAMetalDisplayLink(metalLayer: metalLayer)
        let fastest = Float(window?.screen?.maximumFramesPerSecond ?? 120)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: fastest, preferred: fastest)
        link.delegate = self
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        if let frame = DisplayBackend.screen.take() {
            let start = CACurrentMediaTime()
            renderer.upload(frame)
            uploadSeconds += CACurrentMediaTime() - start
            lastFrame = frame
            framesShown += 1
            if let lastShown { intervals.append((update.targetPresentationTimestamp - lastShown) * 1000) }
            lastShown = update.targetPresentationTimestamp
        } else if !needsRedraw {
            return
        }
        needsRedraw = false
        renderer.draw(into: update.drawable)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        metalLayer.drawableSize = CGSize(width: size.width * 2, height: size.height * 2)
        needsRedraw = true
        window?.invalidateCursorRects(for: self)
    }

    var pictureRect: CGRect { Renderer.fit(renderer.pictureSize ?? bounds.size, in: bounds.size) }

    override func resetCursorRects() {
        if pointer.hidesArrowOverPicture { addCursorRect(pictureRect, cursor: Pointer.blank) }
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    private var reports = 0

    private func report() {
        if let sound = Sound.takeReport() { log(sound) }
        reports += 1
        if reports % 5 == 0 { log(Machine.memoryReport()) }
        let guestFrames = DisplayBackend.screen.takePresentedCount()
        guard framesShown > 0 else { return }
        log(String(format: "frames %d (guest %d), copy+upload %.2f ms, %@, intervals %@", framesShown, guestFrames,
                   uploadSeconds * 1000 / Double(framesShown), lastFrame.map(Self.middle) ?? "",
                   intervals.map { String(format: "%.1f", $0) }.joined(separator: ",")))
        framesShown = 0
        uploadSeconds = 0
        intervals.removeAll(keepingCapacity: true)
    }

    private static func middle(_ frame: Frame) -> String {
        let row = frame.pixels.advanced(by: frame.height / 2 * frame.bytesPerRow).assumingMemoryBound(to: UInt8.self)
        let lit = (0..<frame.bytesPerRow).filter { row[$0] != 0 }.count
        let center = row + frame.width / 2 * 4
        let corner = frame.pixels.advanced(by: 16 * frame.bytesPerRow + 16 * 4).assumingMemoryBound(to: UInt8.self)
        return String(format: "middle row %d bytes lit, centre %02x%02x%02x%02x, corner %02x%02x%02x%02x", lit,
                      center[0], center[1], center[2], center[3], corner[0], corner[1], corner[2], corner[3])
    }

    override func keyDown(with event: NSEvent) {
        // The guest repeats held keys itself (gamescope: 25 a second after 600 ms), so the Mac's repeats are dropped.
        guard !event.isARepeat else { return }
        key(event.keyCode, down: true)
    }

    override func keyUp(with event: NSEvent) { key(event.keyCode, down: false) }

    override func flagsChanged(with event: NSEvent) {
        if event.keyCode == 57 {
            key(57, down: true)
            key(57, down: false)
            return
        }
        guard let bit = Keymap.modifierBits[event.keyCode] else { return }
        key(event.keyCode, down: event.modifierFlags.rawValue & bit != 0)
        let held = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if InputDevice.relativePointer, held == [.control, .option] { pointer.chord(in: window) }
    }

    private func key(_ macCode: UInt16, down: Bool) {
        guard let code = Keymap.linuxCodes[macCode] else { return }
        guard down ? pressedKeys.insert(macCode).inserted : pressedKeys.remove(macCode) != nil else { return }
        InputDevice.keyboard.send([(Linux.EV_KEY, code, down ? 1 : 0)])
    }

    /// Keys and buttons held when the window loses key would never see their release.
    func releaseEverything() {
        pressedKeys.forEach { key($0, down: false) }
        pointer.release()
        if !pressedButtons.isEmpty { InputDevice.pointer.send(pressedButtons.map { (Linux.EV_KEY, $0, 0) }) }
        pressedButtons.removeAll()
    }

    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }
    override func otherMouseDragged(with event: NSEvent) { move(event) }
    override func mouseExited(with event: NSEvent) { if !pointer.captured { pointer.left() } }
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

    private func move(_ event: NSEvent) {
        guard InputDevice.relativePointer else { return InputDevice.pointer.send(position(event)) }
        pointer.moved(event, at: convert(event.locationInWindow, from: nil), picture: pictureRect,
                      guestPixelsPerPoint: Machine.gameWidth.map { CGFloat($0) / pictureRect.width } ?? 2)
    }

    private func button(_ code: UInt16, _ event: NSEvent, down: Bool) {
        guard InputDevice.relativePointer else { return InputDevice.pointer.send(position(event) + [(Linux.EV_KEY, code, down ? 1 : 0)]) }
        if down, code == Linux.BTN_LEFT, !pointer.clicked(in: window) { return swallowedUp = true }
        if !down, code == Linux.BTN_LEFT, swallowedUp { return swallowedUp = false }
        guard down ? pressedButtons.insert(code).inserted : pressedButtons.remove(code) != nil else { return }
        InputDevice.pointer.send([(Linux.EV_KEY, code, down ? 1 : 0)])
    }

    private var swallowedUp = false
    private var pressedButtons: Set<UInt16> = []

    private func position(_ event: NSEvent) -> [(UInt16, UInt16, Int32)] {
        let point = convert(event.locationInWindow, from: nil)
        let picture = pictureRect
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
        let view = PictureView(frame: NSRect(x: 0, y: 0, width: 1440, height: 900))
        window.contentView = view
        window.title = InputDevice.relativePointer ? view.pointer.title : "Tug GPU spike"
        view.pointer.onChange = { [weak self] in
            guard let self else { return }
            self.window.title = view.pointer.title
            self.window.invalidateCursorRects(for: view)
            log("pointer \(view.pointer.captured ? "captured" : "released")")
        }
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        NSApp.activate(ignoringOtherApps: true)
        log("window \(window.windowNumber)")
        let refresh = ProcessInfo.processInfo.environment["SPIKE_REFRESH"].flatMap(UInt32.init) ?? UInt32(screen.maximumFramesPerSecond)
        log("display refresh \(refresh) Hz")
        Machine.start(folder: arguments[1], width: 2880, height: 1800, refresh: refresh)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.resizeOnRequest() }
    }

    /// A test resizes the window without touching the real pointer by writing "<width> <height>" in points to share/window-size.
    private func resizeOnRequest() {
        let request = "\(Machine.folder)/share/window-size"
        guard let text = try? String(contentsOfFile: request, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(atPath: request)
        let points = text.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard points.count == 2 else { return }
        window.setContentSize(NSSize(width: points[0], height: points[1]))
        log("window resized to \(points[0])x\(points[1]) points on request")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private var view: PictureView? { window?.contentView as? PictureView }
    func windowDidResignKey(_ notification: Notification) { view?.releaseEverything() }
    func windowWillMiniaturize(_ notification: Notification) { view?.releaseEverything() }
    func applicationDidResignActive(_ notification: Notification) { view?.releaseEverything() }
    func applicationWillTerminate(_ notification: Notification) {
        view?.pointer.release()
        Machine.network?.stop()
    }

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
