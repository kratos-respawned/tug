// Types "tug", sweeps the pointer across the spike window and clicks once, or with "resize" drags the
// window's bottom-right corner by dx, dy points, posting every event to the app's own pid so the
// owner's keyboard and pointer are untouched.
// With "click" it clicks at x, y points from the content's top left. With "keys" it presses and releases each Mac key code in the list, one after another.
// "move" and "tap" move to, or click at, x, y with no push into the corner first (the window's following mode),
// "nudge" moves by dx, dy in n steps (captured mode), "hold" keeps a key down for some seconds, "chord" presses
// Control+Option, and "strand" presses a key and leaves it down, for a focus-loss test.
// "super" taps the guest's Super key (left Command).
// "drag" holds the button down from x1, y1 to x2, y2 and back, n rounds over s seconds, at about 120 moves a second.
// "type" types text on a US layout, a literal \n for Return.
// Usage: post-input <pid> <window number> [resize <dx> <dy> | keys <code,code,...> | click <x> <y> | move <x> <y> |
//        tap <x> <y> | nudge <dx> <dy> <n> | hold <code> <seconds> | chord | strand <code> | type <text> |
//        drag <x1> <y1> <x2> <y2> <n> <s> | super]
import CoreGraphics
import Foundation

let pid = pid_t(CommandLine.arguments[1])!
let windowNumber = Int64(CommandLine.arguments[2])!
let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(windowNumber)) as! [[String: Any]]
let bounds = CGRect(dictionaryRepresentation: windows[0][kCGWindowBounds as String] as! CFDictionary)!
let titleBar: CGFloat = 28
let content = CGRect(x: bounds.minX, y: bounds.minY + titleBar, width: bounds.width, height: bounds.height - titleBar)

typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
let setWindowLocation = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation"),
                                      to: SetWindowLocation.self)

func post(_ event: CGEvent) {
    setWindowLocation(event, CGPoint(x: event.location.x - bounds.minX, y: event.location.y - bounds.minY))
    event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: windowNumber)
    event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: windowNumber)
    // AppKit takes the target window of a posted mouse event from this private field.
    event.setIntegerValueField(CGEventField(rawValue: 51)!, value: windowNumber)
    event.postToPid(pid)
    usleep(postGap)
}

var postGap: UInt32 = 20_000

var lastPoint: CGPoint?

func mouse(_ type: CGEventType, _ point: CGPoint, delta: CGPoint? = nil) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
    let move = delta ?? lastPoint.map { CGPoint(x: point.x - $0.x, y: point.y - $0.y) } ?? .zero
    event.setDoubleValueField(.mouseEventDeltaX, value: move.x)
    event.setDoubleValueField(.mouseEventDeltaY, value: move.y)
    lastPoint = point
    if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: 1) }
    post(event)
}

if CommandLine.arguments.count == 6, CommandLine.arguments[3] == "resize" {
    let dx = CGFloat(Double(CommandLine.arguments[4])!), dy = CGFloat(Double(CommandLine.arguments[5])!)
    let corner = CGPoint(x: bounds.maxX - 2, y: bounds.maxY - 2)
    mouse(.leftMouseDown, corner)
    for step in 1...20 {
        let t = CGFloat(step) / 20
        mouse(.leftMouseDragged, CGPoint(x: corner.x + t * dx, y: corner.y + t * dy))
        usleep(30_000)
    }
    mouse(.leftMouseUp, CGPoint(x: corner.x + dx, y: corner.y + dy))
    print("dragged the corner of window \(windowNumber) by \(dx), \(dy)")
    exit(0)
}

if CommandLine.arguments.count == 5, CommandLine.arguments[3] == "keys" {
    for key in CommandLine.arguments[4].split(separator: ",").compactMap({ CGKeyCode($0) }) {
        post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!)
        usleep(80_000)
        post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)!)
        usleep(250_000)
    }
    print("posted keys \(CommandLine.arguments[4]) to \(pid)")
    exit(0)
}

if CommandLine.arguments.count == 6, CommandLine.arguments[3] == "click" {
    let point = CGPoint(x: content.minX + CGFloat(Double(CommandLine.arguments[4])!),
                        y: content.minY + CGFloat(Double(CommandLine.arguments[5])!))
    // A relative guest pointer is first pushed into the top-left corner, then moved by the offset.
    mouse(.mouseMoved, content.origin, delta: CGPoint(x: -4000, y: -4000))
    mouse(.mouseMoved, point)
    mouse(.leftMouseDown, point)
    mouse(.leftMouseUp, point)
    print("clicked \(point) in \(pid)")
    exit(0)
}

let command = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : ""
func number(_ i: Int) -> CGFloat { CGFloat(Double(CommandLine.arguments[i])!) }
func inContent(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: content.minX + x, y: content.minY + y) }

switch command {
case "move", "tap":
    let point = inContent(number(4), number(5))
    lastPoint = CGEvent(source: nil)?.location
    mouse(.mouseMoved, point)
    if command == "tap" {
        usleep(100_000)
        mouse(.leftMouseDown, point)
        mouse(.leftMouseUp, point)
    }
    print("\(command) at \(point) in \(pid)")
    exit(0)
case "nudge":
    let steps = Int(CommandLine.arguments[6])!
    let place = CGEvent(source: nil)!.location
    for _ in 0..<steps { mouse(.mouseMoved, place, delta: CGPoint(x: number(4) / CGFloat(steps), y: number(5) / CGFloat(steps))) }
    print("nudged by \(number(4)), \(number(5)) in \(pid)")
    exit(0)
case "hold", "strand":
    let key = CGKeyCode(CommandLine.arguments[4])!
    post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!)
    if command == "strand" { print("left key \(key) down in \(pid)"); exit(0) }
    usleep(UInt32(number(5) * 1_000_000))
    post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)!)
    print("held key \(key) for \(number(5)) s in \(pid)")
    exit(0)
case "super":
    // Left Command, which the window sends as the guest's Super key: down (device bit 0x8) and up.
    for flags in [0x100108, 0x100] as [UInt64] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: flags != 0x100)!
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: flags)
        post(event)
        usleep(50_000)
    }
    print("tapped Super in \(pid)")
    exit(0)
case "drag":
    // Presses at x1, y1, moves to x2, y2 and back n times over the given seconds, then releases.
    let from = inContent(number(4), number(5)), to = inContent(number(6), number(7))
    let rounds = Int(CommandLine.arguments[8])!, seconds = number(9)
    // About 120 moves a second, so the drag is not limited by the input rate on a 120 Hz output.
    postGap = 8_000
    let steps = Int(seconds * 120) / max(rounds * 2, 1)
    lastPoint = from
    mouse(.mouseMoved, from)
    mouse(.leftMouseDown, from)
    for round in 0..<(rounds * 2) {
        let (a, b) = round % 2 == 0 ? (from, to) : (to, from)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            mouse(.leftMouseDragged, CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)))
        }
    }
    mouse(.leftMouseUp, from)
    print("dragged from \(from) to \(to) \(rounds) times in \(pid)")
    exit(0)
case "type":
    // US layout: each character as its Mac key code, with left Shift held for capitals and shifted symbols.
    let plain = Array("asdfhgzxcv bqweryt123465=97-80]ou[ip lj'k;\\,/nm.") + [" ", "`"]
    let shifted = Array("ASDFHGZXCV BQWERYT!@#$^%+(&_*)}OU{IP LJ\"K:|<?NM>") + [" ", "~"]
    func code(_ index: Int) -> CGKeyCode { index < 48 ? CGKeyCode(index) : (index == 48 ? 49 : 50) }
    func shift(_ down: Bool) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: down)!
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: down ? 0x20102 : 0x100)
        post(event)
    }
    let text = CommandLine.arguments[4...].joined(separator: " ").replacingOccurrences(of: "\\n", with: "\n")
    for character in text {
        if character == "\n" {
            post(CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true)!)
            post(CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: false)!)
            continue
        }
        let lower = character == " " ? 48 : plain.firstIndex(of: character)
        let upper = character == " " ? nil : shifted.firstIndex(of: character)
        guard let index = lower ?? upper else { continue }
        if lower == nil { shift(true) }
        post(CGEvent(keyboardEventSource: nil, virtualKey: code(index), keyDown: true)!)
        post(CGEvent(keyboardEventSource: nil, virtualKey: code(index), keyDown: false)!)
        if lower == nil { shift(false) }
        usleep(40_000)
    }
    print("typed \(text.count) characters in \(pid)")
    exit(0)
case "chord":
    // Left Control (device bit 0x1), then left Option (0x20), then both up.
    for (key, flags) in [(59, 0x40001), (58, 0xC0021), (58, 0x40001), (59, 0)] as [(CGKeyCode, UInt64)] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: flags != 0)!
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: flags | 0x100)
        post(event)
        usleep(50_000)
    }
    print("posted Control+Option to \(pid)")
    exit(0)
default:
    break
}

for key: CGKeyCode in [17, 32, 5] {
    post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!)
    post(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)!)
}
for step in 0...50 {
    let t = CGFloat(step) / 50
    mouse(.mouseMoved, CGPoint(x: content.minX + t * (content.width - 1), y: content.minY + t * (content.height - 1)))
}
let middle = CGPoint(x: content.midX, y: content.midY)
mouse(.mouseMoved, middle)
mouse(.leftMouseDown, middle)
mouse(.leftMouseUp, middle)
print("posted to \(pid), window \(windowNumber) at \(content)")
