import Compression
import Foundation

public enum Wire {
    public static let version = 1
    public static let headerSize = 12
    public static let largestPayload = 128 << 20
}

public struct Header: Sendable, Equatable {
    public var length: Int
    public var type: UInt16
    public var surface: UInt32

    public init(length: Int, type: UInt16, surface: UInt32) {
        self.length = length
        self.type = type
        self.surface = surface
    }

    public init(_ bytes: UnsafeRawBufferPointer) throws {
        length = Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 0, as: UInt32.self)))
        type = UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt16.self))
        surface = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self))
        guard length <= Wire.largestPayload else { throw WireError("a message of \(length) bytes is over the limit") }
    }

    var bytes: Data {
        var data = Data(capacity: Wire.headerSize)
        data.append(littleEndian: UInt32(length))
        data.append(littleEndian: type)
        data.append(littleEndian: UInt16(0))
        data.append(littleEndian: surface)
        return data
    }
}

public struct WireError: Error, CustomStringConvertible {
    public let description: String

    init(_ description: String) {
        self.description = description
    }
}

enum MessageType: UInt16 {
    case hello = 1, clipboardOffer, clipboardRequest, clipboardData
    case toplevel = 16, popup, update, remove, frame, cursor, cursorImage, moveRequest, resizeRequest, stateRequest, bye, textInput, dragStatus
    case configure = 48, close, focus, pointerMotion, pointerButton, pointerAxis, pointerLeave, key, modifiers, frameDone, output, popupDismiss
    case textCommit = 60, textPreedit, dragEnter, dragMotion, dragLeave, drop
}

public struct Rect: Codable, Sendable, Equatable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct Size: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

public struct HostHello: Codable, Sendable, Equatable {
    public var version = Wire.version
    public var session: String
    public var scale: Double
    public var screen: Size
    public var keyboard: Keyboard

    public struct Keyboard: Codable, Sendable, Equatable {
        public var layout: String
        public var variant: String
        public var repeatDelay: Int
        public var repeatRate: Int

        public init(layout: String, variant: String, repeatDelay: Int, repeatRate: Int) {
            self.layout = layout
            self.variant = variant
            self.repeatDelay = repeatDelay
            self.repeatRate = repeatRate
        }
    }

    public init(session: String, scale: Double, screen: Size, keyboard: Keyboard) {
        self.session = session
        self.scale = scale
        self.screen = screen
        self.keyboard = keyboard
    }
}

public struct GuestHello: Codable, Sendable, Equatable {
    public var version = Wire.version
    public var session: String
    public var name: String
    public var appId = ""

    public init(session: String, name: String, appId: String) {
        self.session = session
        self.name = name
        self.appId = appId
    }
}

// A toplevel message carries what the app has set; an update carries only what changed.
public struct WindowFields: Codable, Sendable, Equatable {
    public var parent: UInt32?
    public var title: String?
    public var appId: String?
    public var geometry: Rect?
    public var minWidth: Int?
    public var minHeight: Int?
    public var maxWidth: Int?
    public var maxHeight: Int?
    public var decoration: Decoration?
    public var states: [String]?

    public enum Decoration: String, Codable, Sendable {
        case server, client
    }

    public init(parent: UInt32? = nil, title: String? = nil, appId: String? = nil, geometry: Rect? = nil,
                minWidth: Int? = nil, minHeight: Int? = nil, maxWidth: Int? = nil, maxHeight: Int? = nil,
                decoration: Decoration? = nil, states: [String]? = nil) {
        self.parent = parent
        self.title = title
        self.appId = appId
        self.geometry = geometry
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.decoration = decoration
        self.states = states
    }

    public mutating func apply(_ update: WindowFields) {
        parent = update.parent ?? parent
        title = update.title ?? title
        appId = update.appId ?? appId
        geometry = update.geometry ?? geometry
        minWidth = update.minWidth ?? minWidth
        minHeight = update.minHeight ?? minHeight
        maxWidth = update.maxWidth ?? maxWidth
        maxHeight = update.maxHeight ?? maxHeight
        decoration = update.decoration ?? decoration
        states = update.states ?? states
    }
}

public struct PopupPlacement: Codable, Sendable, Equatable {
    public var parent: UInt32
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int
    public var grab: Bool

    public init(parent: UInt32, x: Int, y: Int, width: Int, height: Int, grab: Bool) {
        self.parent = parent
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.grab = grab
    }
}

public struct Configure: Codable, Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var states: [String]

    public init(width: Int, height: Int, states: [String]) {
        self.width = width
        self.height = height
        self.states = states
    }
}

public struct Scroll: Codable, Sendable, Equatable {
    public var dx: Double
    public var dy: Double
    public var stepsX: Int
    public var stepsY: Int
    public var source: Source
    public var momentum: Bool
    public var stop: Bool

    public enum Source: String, Codable, Sendable {
        case wheel, finger
    }

    public init(dx: Double, dy: Double, stepsX: Int, stepsY: Int, source: Source, momentum: Bool, stop: Bool) {
        self.dx = dx
        self.dy = dy
        self.stepsX = stepsX
        self.stepsY = stepsY
        self.source = source
        self.momentum = momentum
        self.stop = stop
    }
}

public struct Modifiers: Codable, Sendable, Equatable {
    public var shift = false
    public var control = false
    public var alt = false
    public var `super` = false
    public var capsLock = false

    public init(shift: Bool = false, control: Bool = false, alt: Bool = false, super: Bool = false, capsLock: Bool = false) {
        self.shift = shift
        self.control = control
        self.alt = alt
        self.super = `super`
        self.capsLock = capsLock
    }
}

public struct Output: Codable, Sendable, Equatable {
    public var scale: Double
    public var usable: Rect

    public init(scale: Double, usable: Rect) {
        self.scale = scale
        self.usable = usable
    }
}

// Where the focused client edits text. Without an enabled text input the host sends keys, never text.
public struct TextInput: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var cursor: Rect

    public init(enabled: Bool, cursor: Rect) {
        self.enabled = enabled
        self.cursor = cursor
    }
}

public struct Preedit: Codable, Sendable, Equatable {
    public var text: String
    // UTF-8 byte offsets into text, -1 for no cursor.
    public var cursorBegin: Int
    public var cursorEnd: Int

    public init(text: String, cursorBegin: Int, cursorEnd: Int) {
        self.text = text
        self.cursorBegin = cursorBegin
        self.cursorEnd = cursorEnd
    }
}

public enum ClipboardMessage: Sendable, Equatable {
    case offer([String])
    case request(String)
    case data(type: String, bytes: Data)

    public static let textType = "text/plain;charset=utf-8"
    public static let textTypes = [textType, "text/plain", "UTF8_STRING", "TEXT", "STRING"]
    public static let htmlType = "text/html"
    public static let pngType = "image/png"
    public static let filesType = "text/uri-list"
}

public struct CursorImage: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var hotX: Int
    public var hotY: Int
    public var scale: Double
    public var pixels: Data

    public init(width: Int, height: Int, hotX: Int, hotY: Int, scale: Double, pixels: Data) {
        self.width = width
        self.height = height
        self.hotX = hotX
        self.hotY = hotY
        self.scale = scale
        self.pixels = pixels
    }
}

public struct Frame: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var scale: Double
    public var opaque: Bool
    public var damage: [Rect]
    public var compressed: Bool
    public var pixelBytes: Int
    // As on the wire: an LZ4 block when compressed.
    public var pixels: Data

    private static let fixedSize = 24

    // pixels: each damage rectangle's rows in turn, 4 bytes a pixel, no padding.
    public init(width: Int, height: Int, scale: Double, opaque: Bool, damage: [Rect], pixels: Data, compress: Bool) {
        self.width = width
        self.height = height
        self.scale = scale
        self.opaque = opaque
        self.damage = damage
        pixelBytes = pixels.count
        let packed = compress ? LZ4.compress(pixels) : nil
        compressed = packed != nil
        self.pixels = packed ?? pixels
    }

    public var coversWholeBuffer: Bool {
        damage.count == 1 && damage[0] == Rect(x: 0, y: 0, width: width, height: height)
    }

    // Calls body with the uncompressed pixel data, decoding into scratch when the frame is compressed.
    public func withPixels<Result>(scratch: inout [UInt8], _ body: (UnsafeRawBufferPointer) -> Result) throws -> Result {
        guard compressed else { return pixels.withUnsafeBytes(body) }
        if scratch.count < pixelBytes { scratch = [UInt8](repeating: 0, count: pixelBytes) }
        let decoded = scratch.withUnsafeMutableBytes { LZ4.decompress(pixels, into: $0, expected: pixelBytes) }
        guard decoded else { throw WireError("an LZ4 frame does not decode to \(pixelBytes) bytes") }
        return scratch.withUnsafeBytes { body(UnsafeRawBufferPointer(rebasing: $0[..<pixelBytes])) }
    }

    var payload: Data {
        var data = Data(capacity: Self.fixedSize + damage.count * 16 + pixels.count)
        data.append(littleEndian: UInt32(width))
        data.append(littleEndian: UInt32(height))
        data.append(littleEndian: UInt32((scale * 120).rounded()))
        data.append(littleEndian: UInt16(compressed ? 1 : 0))
        data.append(littleEndian: UInt16(opaque ? 1 : 0))
        data.append(littleEndian: UInt32(damage.count))
        data.append(littleEndian: UInt32(pixelBytes))
        for rect in damage {
            for value in [rect.x, rect.y, rect.width, rect.height] { data.append(littleEndian: UInt32(value)) }
        }
        data.append(pixels)
        return data
    }

    init(payload: Data) throws {
        let reader = PayloadReader(payload)
        width = try reader.int(at: 0)
        height = try reader.int(at: 4)
        scale = Double(try reader.int(at: 8)) / 120
        let encoding = try reader.uint16(at: 12)
        opaque = try reader.uint16(at: 14) & 1 == 1
        let count = try reader.int(at: 16)
        pixelBytes = try reader.int(at: 20)
        guard encoding <= 1 else { throw WireError("unknown frame encoding \(encoding)") }
        compressed = encoding == 1
        guard count >= 1, Self.fixedSize + count * 16 <= payload.count else { throw WireError("a frame with \(count) rectangles") }
        damage = try (0..<count).map { index in
            let offset = Self.fixedSize + index * 16
            return Rect(x: try reader.int(at: offset), y: try reader.int(at: offset + 4),
                        width: try reader.int(at: offset + 8), height: try reader.int(at: offset + 12))
        }
        pixels = payload.subdata(in: payload.startIndex + Self.fixedSize + count * 16 ..< payload.endIndex)
        let width = width, height = height
        guard damage.allSatisfy({ $0.width >= 1 && $0.height >= 1 && $0.x + $0.width <= width && $0.y + $0.height <= height }),
              damage.reduce(0, { $0 + $1.width * $1.height * 4 }) == pixelBytes,
              compressed || pixels.count == pixelBytes
        else { throw WireError("a frame whose rectangles and pixels disagree") }
    }
}

enum LZ4 {
    static func compress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return nil }
        var output = Data(count: input.count + input.count / 255 + 64)
        let written = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                compression_encode_buffer(destination.baseAddress!, destination.count, source.baseAddress!, source.count, nil, COMPRESSION_LZ4_RAW)
            }
        }
        guard written > 0 else { return nil }
        output.count = written
        return output
    }

    static func decompress(_ input: Data, into destination: UnsafeMutableRawBufferPointer, expected: Int) -> Bool {
        guard expected > 0 else { return input.isEmpty }
        let written = input.withUnsafeBytes { source in
            compression_decode_buffer(destination.baseAddress!, expected, source.baseAddress!, source.count, nil, COMPRESSION_LZ4_RAW)
        }
        return written == expected
    }
}

public enum GuestMessage: Sendable, Equatable {
    case hello(GuestHello)
    case toplevel(WindowFields)
    case popup(PopupPlacement)
    case update(WindowFields)
    case remove
    case frame(Frame)
    case cursor(shape: String)
    case cursorImage(CursorImage)
    case moveRequest
    case resizeRequest(edges: String)
    case stateRequest(String)
    case bye(reason: String)
    case clipboard(ClipboardMessage)
    case textInput(TextInput)
    case dragStatus(accepted: Bool)

    private struct Shape: Codable { var shape: String }
    private struct Edges: Codable { var edges: String }
    private struct StateChange: Codable { var state: String }
    private struct Goodbye: Codable { var reason: String }
    private struct DragAnswer: Codable { var accepted: Bool }

    public func encoded(surface: UInt32 = 0) -> Data {
        switch self {
        case .hello(let hello): message(.hello, surface, json(hello))
        case .toplevel(let fields): message(.toplevel, surface, json(fields))
        case .popup(let placement): message(.popup, surface, json(placement))
        case .update(let fields): message(.update, surface, json(fields))
        case .remove: message(.remove, surface, emptyObject)
        case .frame(let frame): message(.frame, surface, frame.payload)
        case .cursor(let shape): message(.cursor, surface, json(Shape(shape: shape)))
        case .cursorImage(let image): message(.cursorImage, surface, image.payload)
        case .moveRequest: message(.moveRequest, surface, emptyObject)
        case .resizeRequest(let edges): message(.resizeRequest, surface, json(Edges(edges: edges)))
        case .stateRequest(let state): message(.stateRequest, surface, json(StateChange(state: state)))
        case .bye(let reason): message(.bye, surface, json(Goodbye(reason: reason)))
        case .clipboard(let clipboard): clipboard.encoded()
        case .textInput(let textInput): message(.textInput, surface, json(textInput))
        case .dragStatus(let accepted): message(.dragStatus, surface, json(DragAnswer(accepted: accepted)))
        }
    }

    // nil for a type this version does not know, which the reader skips.
    public static func decode(type: UInt16, payload: Data) throws -> GuestMessage? {
        switch MessageType(rawValue: type) {
        case .hello: .hello(try value(payload))
        case .clipboardOffer, .clipboardRequest, .clipboardData: .clipboard(try ClipboardMessage(type: MessageType(rawValue: type)!, payload: payload))
        case .toplevel: .toplevel(try value(payload))
        case .popup: .popup(try value(payload))
        case .update: .update(try value(payload))
        case .remove: .remove
        case .frame: .frame(try Frame(payload: payload))
        case .cursor: .cursor(shape: try value(payload, as: Shape.self).shape)
        case .cursorImage: .cursorImage(try CursorImage(payload: payload))
        case .moveRequest: .moveRequest
        case .resizeRequest: .resizeRequest(edges: try value(payload, as: Edges.self).edges)
        case .stateRequest: .stateRequest(try value(payload, as: StateChange.self).state)
        case .bye: .bye(reason: try value(payload, as: Goodbye.self).reason)
        case .textInput: .textInput(try value(payload))
        case .dragStatus: .dragStatus(accepted: try value(payload, as: DragAnswer.self).accepted)
        default: nil
        }
    }
}

public enum HostMessage: Sendable, Equatable {
    case hello(HostHello)
    case configure(Configure)
    case close
    case focus(Bool)
    case pointerMotion(x: Double, y: Double)
    case pointerLeave
    case pointerButton(button: Int, pressed: Bool)
    case pointerAxis(Scroll)
    case key(code: Int, pressed: Bool)
    case modifiers(Modifiers)
    case frameDone
    case output(Output)
    case popupDismiss
    case clipboard(ClipboardMessage)
    // replace: the text just before the cursor that the commit takes the place of.
    case textCommit(String, replace: String)
    case textPreedit(Preedit)
    // data: each offered MIME type with its data.
    case dragEnter(x: Double, y: Double, data: [String: String])
    case dragMotion(x: Double, y: Double)
    case dragLeave
    case drop

    private struct Focus: Codable { var focused: Bool }

    private struct Position: Codable {
        var x: Double
        var y: Double
        var message: HostMessage { .pointerMotion(x: x, y: y) }
        var dragMotion: HostMessage { .dragMotion(x: x, y: y) }
    }

    private struct Button: Codable {
        var button: Int
        var pressed: Bool
        var message: HostMessage { .pointerButton(button: button, pressed: pressed) }
    }

    private struct Key: Codable {
        var key: Int
        var pressed: Bool
        var message: HostMessage { .key(code: key, pressed: pressed) }
    }

    private struct Commit: Codable {
        var text: String
        var replace: String
        var message: HostMessage { .textCommit(text, replace: replace) }
    }

    private struct DragEntry: Codable {
        var x: Double
        var y: Double
        var data: [String: String]
        var message: HostMessage { .dragEnter(x: x, y: y, data: data) }
    }

    public func encoded(surface: UInt32 = 0) -> Data {
        switch self {
        case .hello(let hello): message(.hello, surface, json(hello))
        case .configure(let configure): message(.configure, surface, json(configure))
        case .close: message(.close, surface, emptyObject)
        case .focus(let focused): message(.focus, surface, json(Focus(focused: focused)))
        case .pointerMotion(let x, let y): message(.pointerMotion, surface, json(Position(x: x, y: y)))
        case .pointerLeave: message(.pointerLeave, surface, Data())
        case .pointerButton(let button, let pressed): message(.pointerButton, surface, json(Button(button: button, pressed: pressed)))
        case .pointerAxis(let scroll): message(.pointerAxis, surface, json(scroll))
        case .key(let code, let pressed): message(.key, surface, json(Key(key: code, pressed: pressed)))
        case .modifiers(let modifiers): message(.modifiers, surface, json(modifiers))
        case .frameDone: message(.frameDone, surface, Data())
        case .output(let output): message(.output, surface, json(output))
        case .popupDismiss: message(.popupDismiss, surface, emptyObject)
        case .clipboard(let clipboard): clipboard.encoded()
        case .textCommit(let text, let replace): message(.textCommit, surface, json(Commit(text: text, replace: replace)))
        case .textPreedit(let preedit): message(.textPreedit, surface, json(preedit))
        case .dragEnter(let x, let y, let data): message(.dragEnter, surface, json(DragEntry(x: x, y: y, data: data)))
        case .dragMotion(let x, let y): message(.dragMotion, surface, json(Position(x: x, y: y)))
        case .dragLeave: message(.dragLeave, surface, Data())
        case .drop: message(.drop, surface, Data())
        }
    }

    public static func decode(type: UInt16, payload: Data) throws -> HostMessage? {
        switch MessageType(rawValue: type) {
        case .hello: .hello(try value(payload))
        case .clipboardOffer, .clipboardRequest, .clipboardData: .clipboard(try ClipboardMessage(type: MessageType(rawValue: type)!, payload: payload))
        case .configure: .configure(try value(payload))
        case .close: .close
        case .focus: .focus(try value(payload, as: Focus.self).focused)
        case .pointerMotion: try value(payload, as: Position.self).message
        case .pointerLeave: .pointerLeave
        case .pointerButton: try value(payload, as: Button.self).message
        case .pointerAxis: .pointerAxis(try value(payload))
        case .key: try value(payload, as: Key.self).message
        case .modifiers: .modifiers(try value(payload))
        case .frameDone: .frameDone
        case .output: .output(try value(payload))
        case .popupDismiss: .popupDismiss
        case .textCommit: try value(payload, as: Commit.self).message
        case .textPreedit: .textPreedit(try value(payload))
        case .dragEnter: try value(payload, as: DragEntry.self).message
        case .dragMotion: try value(payload, as: Position.self).dragMotion
        case .dragLeave: .dragLeave
        case .drop: .drop
        default: nil
        }
    }
}

extension ClipboardMessage {
    private struct Types: Codable { var types: [String] }
    private struct Wanted: Codable { var type: String }

    func encoded() -> Data {
        switch self {
        case .offer(let types): message(.clipboardOffer, 0, json(Types(types: types)))
        case .request(let type): message(.clipboardRequest, 0, json(Wanted(type: type)))
        case .data(let type, let bytes): message(.clipboardData, 0, Data(type.utf8) + [0] + bytes)
        }
    }

    init(type: MessageType, payload: Data) throws {
        switch type {
        case .clipboardOffer: self = .offer(try value(payload, as: Types.self).types)
        case .clipboardRequest: self = .request(try value(payload, as: Wanted.self).type)
        default:
            guard let end = payload.firstIndex(of: 0) else { throw WireError("clipboard data without a type") }
            self = .data(type: String(decoding: payload[..<end], as: UTF8.self), bytes: payload.subdata(in: end + 1 ..< payload.endIndex))
        }
    }
}

extension CursorImage {
    var payload: Data {
        var data = Data(capacity: 20 + pixels.count)
        data.append(littleEndian: UInt32(width))
        data.append(littleEndian: UInt32(height))
        data.append(littleEndian: Int32(hotX))
        data.append(littleEndian: Int32(hotY))
        data.append(littleEndian: UInt32((scale * 120).rounded()))
        data.append(pixels)
        return data
    }

    init(payload: Data) throws {
        let reader = PayloadReader(payload)
        width = try reader.int(at: 0)
        height = try reader.int(at: 4)
        hotX = Int(Int32(bitPattern: UInt32(try reader.int(at: 8))))
        hotY = Int(Int32(bitPattern: UInt32(try reader.int(at: 12))))
        scale = Double(try reader.int(at: 16)) / 120
        guard payload.count == 20 + width * height * 4 else { throw WireError("a cursor image of the wrong size") }
        pixels = payload.subdata(in: payload.startIndex + 20 ..< payload.endIndex)
    }
}

private let emptyObject = Data("{}".utf8)

private func message(_ type: MessageType, _ surface: UInt32, _ payload: Data) -> Data {
    Header(length: payload.count, type: type.rawValue, surface: surface).bytes + payload
}

private func json(_ value: some Encodable) -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try! encoder.encode(value)
}

private func value<T: Decodable>(_ payload: Data, as type: T.Type = T.self) throws -> T {
    try JSONDecoder().decode(T.self, from: payload)
}

private struct PayloadReader {
    let data: Data

    init(_ data: Data) {
        self.data = data
    }

    func int(at offset: Int) throws -> Int {
        guard offset + 4 <= data.count else { throw WireError("a payload cut short") }
        return Int(data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) })
    }

    func uint16(at offset: Int) throws -> UInt16 {
        guard offset + 2 <= data.count else { throw WireError("a payload cut short") }
        return data.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    }
}

extension Data {
    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

// Blocking reads and writes of whole messages on a socket.
public struct MessageSocket: Sendable {
    public let descriptor: Int32

    public init(_ descriptor: Int32) {
        self.descriptor = descriptor
        var noSignal: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    }

    // nil when the other side closed.
    public func read() throws -> (header: Header, payload: Data)? {
        var head = Data(count: Wire.headerSize)
        guard readExactly(into: &head) else { return nil }
        let header = try head.withUnsafeBytes { try Header($0) }
        var payload = Data(count: header.length)
        guard readExactly(into: &payload) else { return nil }
        return (header, payload)
    }

    public func write(_ message: Data) -> Bool {
        message.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let written = Darwin.write(descriptor, bytes.baseAddress! + done, bytes.count - done)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { return false }
                done += written
            }
            return true
        }
    }

    private func readExactly(into data: inout Data) -> Bool {
        let count = data.count
        return data.withUnsafeMutableBytes { bytes in
            var done = 0
            while done < count {
                let got = Darwin.read(descriptor, bytes.baseAddress! + done, count - done)
                if got < 0 && errno == EINTR { continue }
                guard got > 0 else { return false }
                done += got
            }
            return true
        }
    }
}
