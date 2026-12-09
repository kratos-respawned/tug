// Types "tug", sweeps the pointer across the spike window and clicks once, or with "resize" drags the
// window's bottom-right corner by dx, dy points, posting every event to the app's own pid so the
// owner's keyboard and pointer are untouched.
// With "click" it clicks at x, y points from the content's top left. With "keys" it presses and releases each Mac key code in the list, one after another.
// Usage: post-input <pid> <window number> [resize <dx> <dy> | keys <code,code,...> | click <x> <y>]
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
    usleep(20_000)
}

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
