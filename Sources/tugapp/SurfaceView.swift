import AppKit
import IOSurface
import TugWire

// One guest surface's pixels, written on the connection's reading thread. Each frame's damage goes into a buffer the
// screen is not showing; the buffers it skipped catch up from the newest one before their next turn.
final class SurfaceBuffers {
    private var buffers: [IOSurface] = []
    private var stale: [[Rect]] = []
    private var newest: Int?
    private var size = Size(width: 0, height: 0)
    private var scale = 0.0
    private var scratch: [UInt8] = []
    let inFlight = DispatchSemaphore(value: 2)

    func draw(_ frame: Frame) throws -> Picture? {
        if frame.width != size.width || frame.height != size.height || frame.scale != scale {
            guard frame.coversWholeBuffer else { return nil }
            buffers = []
            stale = []
            newest = nil
            size = Size(width: frame.width, height: frame.height)
            scale = frame.scale
        }
        let target = buffers.indices.first { $0 != newest && !buffers[$0].isInUse } ?? addBuffer()
        let buffer = buffers[target]
        buffer.lock(options: [], seed: nil)
        defer { buffer.unlock(options: [], seed: nil) }
        if let newest { copy(Self.uncovered(stale[target], by: frame.damage), from: buffers[newest], to: buffer) }
        if let rows = frame.wholeRows, buffer.bytesPerRow == frame.width * 4 {
            try frame.decode(into: buffer.baseAddress + rows.y * buffer.bytesPerRow)
        } else {
            try frame.withPixels(scratch: &scratch) { pixels in write(frame.damage, from: pixels, to: buffer) }
        }
        for index in stale.indices where index != target { stale[index] = merged(stale[index] + frame.damage) }
        stale[target] = []
        newest = target
        return Picture(buffer: buffer, scale: frame.scale, opaque: frame.opaque)
    }

    private func addBuffer() -> Int {
        let buffer = IOSurface(properties: [.width: size.width, .height: size.height, .bytesPerElement: 4,
                                            .pixelFormat: kCVPixelFormatType_32BGRA])!
        // Core Animation reads the colour space on every commit; a name is cheaper for it than a property list.
        IOSurfaceSetValue(buffer, kIOSurfaceColorSpace, CGColorSpace.sRGB)
        buffers.append(buffer)
        stale.append([Rect(x: 0, y: 0, width: size.width, height: size.height)])
        return buffers.count - 1
    }

    // The stale rectangles this frame's damage does not paint over anyway.
    static func uncovered(_ stale: [Rect], by damage: [Rect]) -> [Rect] {
        stale.filter { rect in !damage.contains { $0.contains(rect) } }
    }

    // Past a whole buffer's worth of rectangles, one rectangle over everything is cheaper to copy.
    private func merged(_ rects: [Rect]) -> [Rect] {
        let area = rects.reduce(0) { $0 + $1.width * $1.height }
        return area >= size.width * size.height || rects.count > 64 ? [Rect(x: 0, y: 0, width: size.width, height: size.height)] : rects
    }

    private func write(_ damage: [Rect], from pixels: UnsafeRawBufferPointer, to buffer: IOSurface) {
        let base = buffer.baseAddress, stride = buffer.bytesPerRow
        var offset = 0
        for rect in damage {
            let rowBytes = rect.width * 4
            for row in 0..<rect.height {
                (base + (rect.y + row) * stride + rect.x * 4).copyMemory(from: pixels.baseAddress! + offset, byteCount: rowBytes)
                offset += rowBytes
            }
        }
    }

    private func copy(_ rects: [Rect], from source: IOSurface, to destination: IOSurface) {
        guard !rects.isEmpty else { return }
        source.lock(options: .readOnly, seed: nil)
        defer { source.unlock(options: .readOnly, seed: nil) }
        let from = source.baseAddress, to = destination.baseAddress, stride = source.bytesPerRow
        for rect in rects {
            for row in rect.y..<rect.y + rect.height {
                let offset = row * stride + rect.x * 4
                (to + offset).copyMemory(from: from + offset, byteCount: rect.width * 4)
            }
        }
    }
}

// A finished frame on its way to the screen. IOSurface is thread safe; only the reading thread writes it, and only
// into buffers the screen is not showing.
struct Picture: @unchecked Sendable {
    let buffer: IOSurface
    let scale: Double
    let opaque: Bool

    var pointSize: CGSize { CGSize(width: Double(buffer.width) / scale, height: Double(buffer.height) / scale) }
}

// Shows a surface's newest picture, its top-left corner at the window's top-left, cropped to the window geometry.
final class SurfaceView: NSView {
    let surface: UInt32
    let input: Input
    private let picture = CALayer()
    private(set) var pictureSize: CGSize = .zero
    var offset: CGPoint = .zero {
        didSet { placePicture() }
    }

    init(surface: UInt32, input: Input) {
        self.surface = surface
        self.input = input
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer!.masksToBounds = true
        picture.anchorPoint = .zero
        picture.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer!.addSublayer(picture)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func show(_ newPicture: Picture) {
        picture.contents = newPicture.buffer
        if picture.contentsScale != newPicture.scale { picture.contentsScale = newPicture.scale }
        if picture.isOpaque != newPicture.opaque { picture.isOpaque = newPicture.opaque }
        if pictureSize != newPicture.pointSize {
            pictureSize = newPicture.pointSize
            placePicture()
        }
    }

    override func layout() {
        super.layout()
        placePicture()
    }

    private func placePicture() {
        picture.frame = CGRect(origin: CGPoint(x: -offset.x, y: -offset.y), size: pictureSize)
    }

    func surfacePoint(_ event: NSEvent) -> CGPoint {
        // An event made in code has no window, and its location is on the screen.
        let inWindow = event.window == nil ? window?.convertPoint(fromScreen: event.locationInWindow) ?? .zero : event.locationInWindow
        let point = convert(inWindow, from: nil)
        return CGPoint(x: point.x + offset.x, y: point.y + offset.y)
    }

    override func mouseMoved(with event: NSEvent) { input.pointerMoved(in: self, event) }
    override func mouseDragged(with event: NSEvent) { input.pointerMoved(in: self, event) }
    override func rightMouseDragged(with event: NSEvent) { input.pointerMoved(in: self, event) }
    override func otherMouseDragged(with event: NSEvent) { input.pointerMoved(in: self, event) }
    override func mouseEntered(with event: NSEvent) { input.pointerMoved(in: self, event) }
    override func mouseExited(with event: NSEvent) { input.pointerLeft(self) }
    override func mouseDown(with event: NSEvent) { input.button(in: self, event, pressed: true) }
    override func mouseUp(with event: NSEvent) { input.button(in: self, event, pressed: false) }
    override func rightMouseDown(with event: NSEvent) { input.button(in: self, event, pressed: true) }
    override func rightMouseUp(with event: NSEvent) { input.button(in: self, event, pressed: false) }
    override func otherMouseDown(with event: NSEvent) { input.button(in: self, event, pressed: true) }
    override func otherMouseUp(with event: NSEvent) { input.button(in: self, event, pressed: false) }
    override func scrollWheel(with event: NSEvent) { input.scroll(in: self, event) }
    override func cursorUpdate(with event: NSEvent) { input.cursors.current.set() }

    @objc func undo(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.z], to: surface) }
    @objc func redo(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.leftShift, Evdev.z], to: surface) }
    @objc func cut(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.x], to: surface) }
    @objc func copy(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.c], to: surface) }
    @objc func paste(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.v], to: surface) }
    @objc override func selectAll(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.a], to: surface) }
}
