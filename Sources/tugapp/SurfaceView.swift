import AppKit
import IOSurface
import Metal
import TugCore
import TugWire

// One guest surface's pixels, written on the connection's reading thread. Each frame's damage goes into a buffer the
// screen is not showing; the buffers it skipped catch up from the newest one before their next turn. A shared
// frame's pixels come from the surface's canvas file instead of the message, and the GPU copies them: on the
// efficiency cores this thread mostly gets, copying a full window with the CPU took six times as long.
final class SurfaceBuffers {
    private let session: String
    private let surface: UInt32
    private let canvasFolder: URL
    private var canvas: CanvasFile?
    private var buffers: [IOSurface] = []
    private var textures: [MTLTexture] = []
    private var stale: [[Rect]] = []
    private var newest: Int?
    private var size = Size(width: 0, height: 0)
    private var scale = 0.0
    private var scratch: [UInt8] = []
    // Raised from 0 to 2: libdispatch traps on freeing a semaphore below its starting value, as when a window closes
    // with a frame in flight.
    let inFlight = DispatchSemaphore(value: 0)

    private static let device = MTLCreateSystemDefaultDevice()!
    private static let queue = device.makeCommandQueue()!

    init(session: String, surface: UInt32, canvasFolder: URL = Paths.frames) {
        self.session = session
        self.surface = surface
        self.canvasFolder = canvasFolder
        inFlight.signal()
        inFlight.signal()
    }

    func draw(_ frame: Frame) throws -> Picture? {
        if frame.width != size.width || frame.height != size.height || frame.scale != scale {
            guard frame.coversWholeBuffer else { return nil }
            buffers = []
            textures = []
            stale = []
            newest = nil
            size = Size(width: frame.width, height: frame.height)
            scale = frame.scale
        }
        let target = buffers.indices.first { $0 != newest && !buffers[$0].isInUse } ?? addBuffer()
        let catchUp = newest.map { _ in Self.uncovered(stale[target], by: frame.damage) } ?? []
        if frame.encoding == .shared {
            try copyOnGPU(catchUp, damage: frame.damage, from: canvas(for: frame), into: target)
        } else {
            try drawOnCPU(frame, catchUp: catchUp, into: buffers[target])
        }
        for index in stale.indices where index != target { stale[index] = merged(stale[index] + frame.damage) }
        stale[target] = []
        newest = target
        return Picture(buffer: buffers[target], scale: frame.scale, opaque: frame.opaque)
    }

    // The stale rectangles this frame's damage does not paint over anyway.
    static func uncovered(_ stale: [Rect], by damage: [Rect]) -> [Rect] {
        stale.filter { rect in !damage.contains { $0.contains(rect) } }
    }

    private func drawOnCPU(_ frame: Frame, catchUp: [Rect], into buffer: IOSurface) throws {
        buffer.lock(options: [], seed: nil)
        defer { buffer.unlock(options: [], seed: nil) }
        if let newest, !catchUp.isEmpty {
            let source = buffers[newest]
            source.lock(options: .readOnly, seed: nil)
            copy(catchUp, from: source.baseAddress, stride: source.bytesPerRow, to: buffer)
            source.unlock(options: .readOnly, seed: nil)
        }
        if let rows = frame.wholeRows, buffer.bytesPerRow == frame.width * 4 {
            try frame.decode(into: buffer.baseAddress + rows.y * buffer.bytesPerRow)
        } else {
            try frame.withPixels(scratch: &scratch) { pixels in write(frame.damage, from: pixels, to: buffer) }
        }
    }

    private func copyOnGPU(_ catchUp: [Rect], damage: [Rect], from canvas: CanvasFile, into target: Int) {
        let commands = Self.queue.makeCommandBuffer()!
        let blit = commands.makeBlitCommandEncoder()!
        let stride = size.width * 4
        if let newest {
            for rect in catchUp {
                blit.copy(from: textures[newest], sourceSlice: 0, sourceLevel: 0, sourceOrigin: rect.origin, sourceSize: rect.size,
                          to: textures[target], destinationSlice: 0, destinationLevel: 0, destinationOrigin: rect.origin)
            }
        }
        for rect in damage {
            blit.copy(from: canvas.buffer, sourceOffset: rect.y * stride + rect.x * 4, sourceBytesPerRow: stride,
                      sourceBytesPerImage: rect.height * stride, sourceSize: rect.size, to: textures[target], destinationSlice: 0,
                      destinationLevel: 0, destinationOrigin: rect.origin)
        }
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
    }

    private func canvas(for frame: Frame) throws -> CanvasFile {
        let name = frame.canvasName(session: session, surface: surface)
        if let canvas, canvas.name == name { return canvas }
        canvas = nil
        let file = try CanvasFile(folder: canvasFolder, name: name, length: frame.width * frame.height * 4, device: Self.device)
        canvas = file
        return file
    }

    private func addBuffer() -> Int {
        let buffer = IOSurface(properties: [.width: size.width, .height: size.height, .bytesPerElement: 4,
                                            .pixelFormat: kCVPixelFormatType_32BGRA])!
        // Core Animation reads the colour space on every commit; a name is cheaper for it than a property list.
        IOSurfaceSetValue(buffer, kIOSurfaceColorSpace, CGColorSpace.sRGB)
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size.width, height: size.height,
                                                                   mipmapped: false)
        description.storageMode = .shared
        buffers.append(buffer)
        textures.append(Self.device.makeTexture(descriptor: description, iosurface: buffer, plane: 0)!)
        stale.append([Rect(x: 0, y: 0, width: size.width, height: size.height)])
        return buffers.count - 1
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

    private func copy(_ rects: [Rect], from source: UnsafeRawPointer, stride: Int, to destination: IOSurface) {
        let to = destination.baseAddress, toStride = destination.bytesPerRow
        for rect in rects {
            for row in rect.y..<rect.y + rect.height {
                (to + row * toStride + rect.x * 4).copyMemory(from: source + row * stride + rect.x * 4, byteCount: rect.width * 4)
            }
        }
    }
}

// A surface's canvas file in the frames folder, mapped for reading and seen by the GPU without a copy. The guest
// makes a new file for every size and never shrinks one, so the mapping stays whole while it is read.
final class CanvasFile {
    let name: String
    let buffer: MTLBuffer
    private let mapped: UnsafeMutableRawPointer
    private let length: Int

    init(folder: URL, name: String, length: Int, device: MTLDevice) throws {
        let descriptor = open(folder.appending(path: name).path, O_RDONLY)
        guard descriptor >= 0 else { throw POSIXError.current }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0, Int(status.st_size) >= length else { throw POSIXError(.EINVAL) }
        // Metal takes whole pages; the rest of the last page past the end of the file reads as zeros.
        let pages = (length + Int(getpagesize()) - 1) / Int(getpagesize()) * Int(getpagesize())
        guard let mapped = mmap(nil, pages, PROT_READ, MAP_SHARED, descriptor, 0), mapped != MAP_FAILED else { throw POSIXError.current }
        guard let buffer = device.makeBuffer(bytesNoCopy: mapped, length: pages, options: .storageModeShared, deallocator: nil) else {
            munmap(mapped, pages)
            throw POSIXError(.ENOMEM)
        }
        self.name = name
        self.buffer = buffer
        self.mapped = mapped
        self.length = pages
    }

    deinit {
        munmap(mapped, length)
    }
}

private extension Rect {
    var origin: MTLOrigin { MTLOrigin(x: x, y: y, z: 0) }
    var size: MTLSize { MTLSize(width: width, height: height, depth: 1) }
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
    // Mac points per surface point: below 1 when the window shows the app smaller than it draws.
    var zoom = 1.0 {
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
        registerForDraggedTypes(Drops.types)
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
        picture.frame = CGRect(x: -offset.x * zoom, y: -offset.y * zoom, width: pictureSize.width * zoom, height: pictureSize.height * zoom)
    }

    func surfacePoint(_ event: NSEvent) -> CGPoint {
        // An event made in code has no window, and its location is on the screen.
        surfacePoint(inWindow: event.window == nil ? window?.convertPoint(fromScreen: event.locationInWindow) ?? .zero : event.locationInWindow)
    }

    func surfacePoint(inWindow location: CGPoint) -> CGPoint {
        let point = convert(location, from: nil)
        return CGPoint(x: point.x / zoom + offset.x, y: point.y / zoom + offset.y)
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
    override func magnify(with event: NSEvent) { input.pinch(in: self, event) }
    override func cursorUpdate(with event: NSEvent) { input.cursors.current.set() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { input.drops.entered(sender, in: self) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { input.drops.moved(sender, in: self) }
    override func draggingExited(_ sender: NSDraggingInfo?) { input.drops.left(self) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { input.drops.dropped(on: self) }

    @objc func undo(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.z], to: surface) }
    @objc func redo(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.leftShift, Evdev.z], to: surface) }
    @objc func cut(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.x], to: surface) }
    @objc func copy(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.c], to: surface) }
    @objc func paste(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.v], to: surface) }
    @objc override func selectAll(_ sender: Any?) { input.sendChord([Evdev.leftControl, Evdev.a], to: surface) }
}
