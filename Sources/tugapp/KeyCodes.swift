import AppKit
import TugCore
import TugWire

enum MacKey {
    case down(code: UInt16, flags: NSEvent.ModifierFlags)
    case up(code: UInt16)
    case flagsChanged(code: UInt16, flags: NSEvent.ModifierFlags)
}

// Turns Mac key events into Linux evdev key presses for the physical keys, so the guest's xkb layout makes the characters.
struct KeyTranslator {
    var appKeys: Settings.AppKeys
    var isISO: Bool
    private(set) var held: [Int] = []
    private(set) var capsLock = false
    private var keptByMac: Set<UInt16> = []

    init(appKeys: Settings.AppKeys, isISO: Bool) {
        self.appKeys = appKeys
        self.isISO = isISO
    }

    // nil: the Mac keeps the event (Cmd+Q, Cmd+H, Cmd+M, Cmd+`, Ctrl+Cmd+F, and Cmd+W when keepingClose), so its menus
    // and the system handle it.
    mutating func translate(_ key: MacKey, keepingClose: Bool = false) -> [HostMessage]? {
        switch key {
        case .down(let code, let flags):
            guard !Self.keptByMac(code, flags, keepingClose: keepingClose) else {
                keptByMac.insert(code)
                return nil
            }
            guard let evdev = evdev(code), !held.contains(evdev) else { return [] }
            var messages = matchModifiers(to: flags)
            held.append(evdev)
            messages.append(.key(code: evdev, pressed: true))
            return messages
        case .up(let code):
            if keptByMac.remove(code) != nil { return nil }
            guard let evdev = evdev(code), let index = held.firstIndex(of: evdev) else { return [] }
            held.remove(at: index)
            return [.key(code: evdev, pressed: false)]
        case .flagsChanged(let code, let flags):
            if code == Self.capsLockKey {
                capsLock = flags.contains(.capsLock)
                return [.key(code: Evdev.capsLock, pressed: true), .key(code: Evdev.capsLock, pressed: false)]
            }
            guard let evdev = evdev(code), let mask = Self.deviceMasks[code] else { return [] }
            let pressed = flags.rawValue & mask != 0
            guard pressed != held.contains(evdev) else { return [] }
            if pressed { held.append(evdev) } else { held.removeAll { $0 == evdev } }
            return [.key(code: evdev, pressed: pressed)]
        }
    }

    // A modifier pressed while another app was in front sends no flagsChanged here, so a key press brings them in line.
    private mutating func matchModifiers(to flags: NSEvent.ModifierFlags) -> [HostMessage] {
        let modifiers: [(flag: NSEvent.ModifierFlags, keys: [Int])] = [(.shift, [0x38, 0x3C]), (.control, [0x3B, 0x3E]), (.option, [0x3A, 0x3D]),
                                                                       (.command, [0x37, 0x36])].map { ($0, $1.compactMap { evdev(UInt16($0)) }) }
        var messages: [HostMessage] = []
        var wanted: Set<Int> = []
        for modifier in modifiers where flags.contains(modifier.flag) {
            wanted.formUnion(modifier.keys)
            guard !modifier.keys.contains(where: held.contains) else { continue }
            held.append(modifier.keys[0])
            messages.append(.key(code: modifier.keys[0], pressed: true))
        }
        for key in modifiers.flatMap(\.keys) where held.contains(key) && !wanted.contains(key) {
            held.removeAll { $0 == key }
            messages.append(.key(code: key, pressed: false))
        }
        return messages
    }

    mutating func releaseAll() -> [HostMessage] {
        defer {
            held = []
            keptByMac = []
        }
        return held.reversed().map { .key(code: $0, pressed: false) }
    }

    var modifiers: Modifiers {
        func holds(_ keys: Int...) -> Bool { keys.contains { held.contains($0) } }
        return Modifiers(shift: holds(Evdev.leftShift, Evdev.rightShift), control: holds(Evdev.leftControl, Evdev.rightControl),
                         alt: holds(Evdev.leftAlt, Evdev.rightAlt), super: holds(Evdev.leftSuper, Evdev.rightSuper), capsLock: capsLock)
    }

    // A press and release of each key, as the Edit menu sends Ctrl+C.
    static func chord(_ keys: [Int]) -> [HostMessage] {
        keys.map { .key(code: $0, pressed: true) } + keys.reversed().map { .key(code: $0, pressed: false) }
    }

    func evdev(_ code: UInt16) -> Int? {
        switch code {
        case Self.leftCommand: appKeys == .mac ? Evdev.leftControl : Evdev.leftSuper
        case Self.rightCommand: appKeys == .mac ? Evdev.rightControl : Evdev.rightSuper
        case Self.isoSection where isISO: Evdev.grave
        case Self.grave where isISO: Evdev.isoExtra
        default: Self.table[code]
        }
    }

    private static func keptByMac(_ code: UInt16, _ flags: NSEvent.ModifierFlags, keepingClose: Bool) -> Bool {
        let held = flags.intersection([.command, .control, .option, .shift])
        if held == [.command] { return [0x0C, 0x04, 0x2E, grave, 0x30].contains(code) || keepingClose && code == closeKey }
        if held == [.command, .option] { return code == 0x04 }
        return held == [.command, .control] && code == 0x03
    }

    private static let leftCommand: UInt16 = 0x37
    private static let rightCommand: UInt16 = 0x36
    private static let capsLockKey: UInt16 = 0x39
    private static let isoSection: UInt16 = 0x0A
    private static let grave: UInt16 = 0x32
    private static let closeKey: UInt16 = 0x0D

    // The left and right modifier bits of NSEvent's device-dependent flags (NX_DEVICE*KEYMASK).
    private static let deviceMasks: [UInt16: UInt] = [
        0x3B: 0x0001, 0x38: 0x0002, 0x3C: 0x0004, 0x37: 0x0008, 0x36: 0x0010, 0x3A: 0x0020, 0x3D: 0x0040, 0x3E: 0x2000,
    ]

    // macOS virtual key codes (kVK_*) to evdev KEY_* codes, by physical position on an ANSI keyboard.
    private static let table: [UInt16: Int] = [
        0x00: 30, 0x01: 31, 0x02: 32, 0x03: 33, 0x04: 35, 0x05: 34, 0x06: 44, 0x07: 45, 0x08: 46, 0x09: 47,
        0x0A: Evdev.isoExtra, 0x0B: 48, 0x0C: 16, 0x0D: 17, 0x0E: 18, 0x0F: 19, 0x10: 21, 0x11: 20,
        0x12: 2, 0x13: 3, 0x14: 4, 0x15: 5, 0x16: 7, 0x17: 6, 0x18: 13, 0x19: 10, 0x1A: 8, 0x1B: 12, 0x1C: 9, 0x1D: 11,
        0x1E: 27, 0x1F: 24, 0x20: 22, 0x21: 26, 0x22: 23, 0x23: 25, 0x24: 28, 0x25: 38, 0x26: 36, 0x27: 40, 0x28: 37,
        0x29: 39, 0x2A: 43, 0x2B: 51, 0x2C: 53, 0x2D: 49, 0x2E: 50, 0x2F: 52, 0x30: 15, 0x31: 57, 0x32: Evdev.grave, 0x33: 14,
        0x35: 1, 0x38: Evdev.leftShift, 0x3A: Evdev.leftAlt, 0x3B: Evdev.leftControl, 0x3C: Evdev.rightShift,
        0x3D: Evdev.rightAlt, 0x3E: Evdev.rightControl,
        0x40: 187, 0x41: 83, 0x43: 55, 0x45: 78, 0x47: 69, 0x48: 115, 0x49: 114, 0x4A: 113, 0x4B: 98, 0x4C: 96, 0x4E: 74,
        0x4F: 188, 0x50: 189, 0x51: 117, 0x52: 82, 0x53: 79, 0x54: 80, 0x55: 81, 0x56: 75, 0x57: 76, 0x58: 77, 0x59: 71,
        0x5A: 190, 0x5B: 72, 0x5C: 73, 0x5D: 124, 0x5E: 89, 0x5F: 95,
        0x60: 63, 0x61: 64, 0x62: 65, 0x63: 61, 0x64: 66, 0x65: 67, 0x66: 123, 0x67: 87, 0x68: 122, 0x69: 183, 0x6A: 186,
        0x6B: 184, 0x6D: 68, 0x6E: 127, 0x6F: 88, 0x71: 185, 0x72: 110, 0x73: 102, 0x74: 104, 0x75: 111, 0x76: 62,
        0x77: 107, 0x78: 60, 0x79: 109, 0x7A: 59, 0x7B: 105, 0x7C: 106, 0x7D: 108, 0x7E: 103,
    ]
}

enum Evdev {
    static let grave = 41
    static let isoExtra = 86
    static let capsLock = 58
    static let leftShift = 42
    static let rightShift = 54
    static let leftControl = 29
    static let rightControl = 97
    static let leftAlt = 56
    static let rightAlt = 100
    static let leftSuper = 125
    static let rightSuper = 126
    static let z = 44
    static let x = 45
    static let c = 46
    static let v = 47
    static let a = 30

    static let leftButton = 272
    static let rightButton = 273
    static let middleButton = 274
    static let backButton = 275
    static let forwardButton = 276
}
