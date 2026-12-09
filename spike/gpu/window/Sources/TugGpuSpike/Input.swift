import CKrun
import Darwin
import Foundation
import os

enum Linux {
    static let EV_SYN: UInt16 = 0, EV_KEY: UInt16 = 1, EV_REL: UInt16 = 2, EV_ABS: UInt16 = 3
    static let ABS_X: UInt16 = 0, ABS_Y: UInt16 = 1
    static let REL_X: UInt16 = 0, REL_Y: UInt16 = 1
    static let REL_HWHEEL: UInt16 = 6, REL_WHEEL: UInt16 = 8
    static let BTN_LEFT: UInt16 = 0x110, BTN_RIGHT: UInt16 = 0x111, BTN_MIDDLE: UInt16 = 0x112, BTN_TOUCH: UInt16 = 0x14a
    static let INPUT_PROP_DIRECT: UInt16 = 1
    static let BUS_VIRTUAL: UInt16 = 6
    static let pointerMax: Int32 = 32767
}

final class InputDevice {
    private let name: String
    private let product: UInt16
    private let capabilities: [UInt16: [UInt16]]
    private let absolute: Bool
    private let properties: [UInt16]
    private var lock = os_unfair_lock()
    private var pending: [krun_input_event] = []
    private var next = 0
    private var active = false
    private let readEnd: Int32
    private let writeEnd: Int32

    init(name: String, product: UInt16, capabilities: [UInt16: [UInt16]], absolute: Bool = false, properties: [UInt16] = []) {
        self.name = name
        self.product = product
        self.capabilities = capabilities
        self.absolute = absolute
        self.properties = properties
        var ends: [Int32] = [0, 0]
        precondition(pipe(&ends) == 0)
        readEnd = ends[0]
        writeEnd = ends[1]
        for end in ends { _ = fcntl(end, F_SETFL, fcntl(end, F_GETFL) | O_NONBLOCK) }
    }

    func send(_ events: [(UInt16, UInt16, Int32)]) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard active, pending.count - next < 4096 else { return }
        let wasEmpty = next == pending.count
        for (type, code, value) in events {
            pending.append(krun_input_event(type: type, code: code, value: UInt32(bitPattern: value)))
        }
        pending.append(krun_input_event(type: Linux.EV_SYN, code: 0, value: 0))
        if wasEmpty {
            var byte: UInt8 = 1
            _ = write(writeEnd, &byte, 1)
        }
    }

    private func activate() {
        os_unfair_lock_lock(&lock)
        active = true
        os_unfair_lock_unlock(&lock)
    }

    private func nextEvent(_ out: UnsafeMutablePointer<krun_input_event>) -> Int32 {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        guard next < pending.count else {
            pending.removeAll(keepingCapacity: true)
            next = 0
            emptyPipe()
            return 0
        }
        out.pointee = pending[next]
        next += 1
        return 1
    }

    private func emptyPipe() {
        var buffer = [UInt8](repeating: 0, count: 64)
        while read(readEnd, &buffer, buffer.count) > 0 {}
    }

    private static func bitmap(_ codes: [UInt16], _ buffer: UnsafeMutablePointer<UInt8>?, _ length: Int) -> Int32 {
        guard let buffer, let highest = codes.max() else { return 0 }
        let bytes = min(Int(highest) / 8 + 1, length)
        for i in 0..<bytes { buffer[i] = 0 }
        for code in codes where Int(code) / 8 < bytes { buffer[Int(code) / 8] |= UInt8(1 << (code % 8)) }
        return Int32(bytes)
    }

    private static func text(_ value: String, _ buffer: UnsafeMutablePointer<UInt8>?, _ length: Int) -> Int32 {
        guard let buffer else { return 0 }
        let bytes = Array(value.utf8.prefix(length))
        for (i, byte) in bytes.enumerated() { buffer[i] = byte }
        return Int32(bytes.count)
    }

    private static func device(_ pointer: UnsafeMutableRawPointer?) -> InputDevice {
        Unmanaged<InputDevice>.fromOpaque(pointer!).takeUnretainedValue()
    }

    func attach(to ctx: UInt32) -> Int32 {
        let me = Unmanaged.passRetained(self).toOpaque()
        var config = krun_input_config()
        config.features = UInt64(KRUN_INPUT_CONFIG_FEATURE_QUERY)
        config.create_userdata = me
        config.create = { instance, userdata, _ in
            instance?.pointee = UnsafeMutableRawPointer(mutating: userdata)
            return 0
        }
        config.vtable.destroy = { _ in 0 }
        config.vtable.query_device_name = { device, buffer, length in InputDevice.text(InputDevice.device(device).name, buffer, length) }
        config.vtable.query_serial_name = { device, buffer, length in InputDevice.text(InputDevice.device(device).name, buffer, length) }
        config.vtable.query_device_ids = { device, ids in
            ids?.pointee = krun_input_device_ids(bustype: Linux.BUS_VIRTUAL, vendor: 0x1af4,
                                                 product: InputDevice.device(device).product, version: 1)
            return 0
        }
        config.vtable.query_event_capabilities = { device, type, buffer, length in
            guard let codes = InputDevice.device(device).capabilities[UInt16(type)] else { return 0 }
            return InputDevice.bitmap(codes, buffer, length)
        }
        config.vtable.query_abs_info = { device, axis, info in
            let isPointerAxis = InputDevice.device(device).absolute && (axis == Linux.ABS_X || axis == Linux.ABS_Y)
            info?.pointee = krun_input_absinfo(min: 0, max: isPointerAxis ? UInt32(Linux.pointerMax) : 0, fuzz: 0, flat: 0, res: 0)
            return 0
        }
        config.vtable.query_properties = { device, buffer, length in
            InputDevice.bitmap(InputDevice.device(device).properties, buffer, length)
        }

        var events = krun_input_event_provider()
        events.features = UInt64(KRUN_INPUT_EVENT_PROVIDER_FEATURE_QUEUE)
        events.create_userdata = me
        events.create = { instance, userdata, _ in
            let pointer = UnsafeMutableRawPointer(mutating: userdata)
            InputDevice.device(pointer).activate()
            instance?.pointee = pointer
            return 0
        }
        events.vtable.destroy = { _ in 0 }
        events.vtable.get_ready_efd = { device in InputDevice.device(device).readEnd }
        events.vtable.next_event = { device, out in
            guard let out else { return KRUN_INPUT_ERR_INVALID_PARAM }
            return InputDevice.device(device).nextEvent(out)
        }
        return krun_add_input_device(ctx, &config, MemoryLayout<krun_input_config>.size,
                                     &events, MemoryLayout<krun_input_event_provider>.size)
    }

    static let keyboard = InputDevice(name: "Tug keyboard", product: 1,
                                      capabilities: [Linux.EV_KEY: Array(Keymap.linuxCodes.values)])
    // gamescope reads only relative motion from a pointer, so SPIKE_POINTER=relative gives it REL_X and REL_Y instead,
    // and absolute positions go through a touchscreen, which gamescope's hover touch mode turns into a cursor warp.
    static let relativePointer = ProcessInfo.processInfo.environment["SPIKE_POINTER"] == "relative"
    static let pointer = relativePointer
        ? InputDevice(name: "Tug pointer", product: 3, capabilities: [
            Linux.EV_KEY: [Linux.BTN_LEFT, Linux.BTN_RIGHT, Linux.BTN_MIDDLE],
            Linux.EV_REL: [Linux.REL_X, Linux.REL_Y, Linux.REL_WHEEL, Linux.REL_HWHEEL],
        ])
        : InputDevice(name: "Tug pointer", product: 3, capabilities: [
            Linux.EV_KEY: [Linux.BTN_LEFT, Linux.BTN_RIGHT, Linux.BTN_MIDDLE],
            Linux.EV_REL: [Linux.REL_WHEEL, Linux.REL_HWHEEL],
            Linux.EV_ABS: [Linux.ABS_X, Linux.ABS_Y],
        ], absolute: true)
    static let touch = InputDevice(name: "Tug touch", product: 4, capabilities: [
        Linux.EV_KEY: [Linux.BTN_TOUCH],
        Linux.EV_ABS: [Linux.ABS_X, Linux.ABS_Y],
    ], absolute: true, properties: [Linux.INPUT_PROP_DIRECT])
}

enum Keymap {
    static let linuxCodes: [UInt16: UInt16] = [
        0: 30, 1: 31, 2: 32, 3: 33, 4: 35, 5: 34, 6: 44, 7: 45, 8: 46, 9: 47, 11: 48, 12: 16, 13: 17,
        14: 18, 15: 19, 16: 21, 17: 20, 31: 24, 32: 22, 34: 23, 35: 25, 37: 38, 38: 36, 40: 37,
        45: 49, 46: 50, 39: 40, 41: 39, 42: 43, 43: 51, 44: 53, 47: 52, 24: 13, 27: 12, 33: 26, 30: 27, 50: 41,
        117: 111, 115: 102, 119: 107, 116: 104, 121: 109,
        122: 59, 120: 60, 99: 61, 118: 62, 96: 63, 97: 64, 98: 65, 100: 66, 101: 67, 109: 68, 103: 87, 111: 88,
        18: 2, 19: 3, 20: 4, 21: 5, 23: 6, 22: 7, 26: 8, 28: 9, 25: 10, 29: 11,
        36: 28, 53: 1, 48: 15, 49: 57, 51: 14,
        123: 105, 124: 106, 125: 108, 126: 103,
        56: 42, 60: 54, 59: 29, 62: 97, 58: 56, 61: 100, 55: 125, 54: 126, 57: 58,
    ]

    /// The device-dependent flag bit of each modifier key, so a left and a right key are told apart.
    static let modifierBits: [UInt16: UInt] = [
        59: 0x1, 56: 0x2, 60: 0x4, 55: 0x8, 54: 0x10, 58: 0x20, 61: 0x40, 62: 0x2000,
    ]
}
