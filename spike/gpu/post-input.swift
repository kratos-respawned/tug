// Types "tug", sweeps the pointer across the spike window and clicks once, or with "resize" drags the
// window's bottom-right corner by dx, dy points, posting every event to the app's own pid so the
// owner's keyboard and pointer are untouched.
// Usage: post-input <pid> <window number> [resize <dx> <dy>]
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

func mouse(_ type: CGEventType, _ point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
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
