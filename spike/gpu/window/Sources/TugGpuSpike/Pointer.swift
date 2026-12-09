import AppKit
import CoreGraphics

/// How the Mac pointer drives the guest's in game mode (gamescope draws the only cursor seen there).
/// Following: the guest cursor sits under the Mac pointer, placed through the touchscreen in gamescope's hover
/// mode, and the Mac arrow is hidden over the picture. Captured: the Mac cursor is hidden and detached from the
/// mouse, and raw deltas move the guest cursor, for games that look with the mouse.
/// Control+Option switches between them; losing key, minimising and quitting always release.
final class Pointer {
    enum Mode: String { case follow, capture }

    let preferred: Mode
    private(set) var captured = false
    private var touching = false
    private var unsentMotion = CGPoint.zero
    /// Where the guest cursor is, as a fraction of the picture, to put the Mac pointer there on release.
    private var guestSpot = CGPoint(x: 0.5, y: 0.5)
    var onChange: (() -> Void)?

    init() {
        preferred = Mode(rawValue: ProcessInfo.processInfo.environment["SPIKE_CURSOR"] ?? "") ?? .follow
        Pointer.releaseOnExit()
    }

    var title: String {
        if captured { return "Tug GPU spike - pointer captured, Control+Option releases it" }
        return preferred == .follow ? "Tug GPU spike - Control+Option captures the pointer"
                                    : "Tug GPU spike - click the picture to capture the pointer"
    }

    var hidesArrowOverPicture: Bool { preferred == .follow && !captured }

    /// A move over the view: `point` in view coordinates, `picture` the rect the guest picture fills.
    func moved(_ event: NSEvent, at point: CGPoint, picture: CGRect, guestPixelsPerPoint: CGFloat) {
        if captured { return relative(event, scale: guestPixelsPerPoint, picture: picture) }
        guard preferred == .follow else { return }
        guard picture.contains(point) else { return lift() }
        let x = (point.x - picture.minX) / picture.width, y = (picture.maxY - point.y) / picture.height
        guestSpot = CGPoint(x: x, y: y)
        let place = [(Linux.EV_ABS, Linux.ABS_X, Pointer.axis(x)), (Linux.EV_ABS, Linux.ABS_Y, Pointer.axis(y))]
        InputDevice.touch.send(touching ? place : place + [(Linux.EV_KEY, Linux.BTN_TOUCH, 1)])
        touching = true
    }

    func left() { lift() }

    /// Whether the click should reach the guest; a click that captures does not.
    func clicked(in window: NSWindow?) -> Bool {
        guard preferred == .capture, !captured else { return true }
        capture(window)
        return false
    }

    func chord(in window: NSWindow?) {
        if captured { release(putPointerOnGuestCursor: true, in: window) } else { capture(window) }
    }

    func capture(_ window: NSWindow?) {
        guard !captured, let window, window.isKeyWindow, !window.isMiniaturized else { return }
        lift()
        captured = true
        // Mouse events keep going to the window under the frozen pointer, so it is parked over the guest cursor.
        warpToGuestCursor(in: window)
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        onChange?()
    }

    func release(putPointerOnGuestCursor: Bool = false, in window: NSWindow? = nil) {
        guard captured else { return }
        captured = false
        if putPointerOnGuestCursor { warpToGuestCursor(in: window) }
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
        onChange?()
    }

    private func warpToGuestCursor(in window: NSWindow?) {
        guard let window, let view = window.contentView as? PictureView else { return }
        let picture = view.pictureRect
        let inView = CGPoint(x: picture.minX + guestSpot.x * picture.width, y: picture.maxY - guestSpot.y * picture.height)
        let onScreen = window.convertPoint(toScreen: view.convert(inView, to: nil))
        CGWarpMouseCursorPosition(CGPoint(x: onScreen.x, y: NSScreen.screens[0].frame.maxY - onScreen.y))
    }

    private func lift() {
        guard touching else { return }
        touching = false
        InputDevice.touch.send([(Linux.EV_KEY, Linux.BTN_TOUCH, 0)])
    }

    private func relative(_ event: NSEvent, scale: CGFloat, picture: CGRect) {
        var dx = event.deltaX, dy = event.deltaY
        if let raw = event.cgEvent, Pointer.rawMotion {
            let rx = raw.getDoubleValueField(CGEventField(rawValue: 170)!), ry = raw.getDoubleValueField(CGEventField(rawValue: 171)!)
            if rx != 0 || ry != 0 { dx = rx; dy = ry }
        }
        guestSpot.x = min(max(guestSpot.x + dx / picture.width, 0), 1)
        guestSpot.y = min(max(guestSpot.y + dy / picture.height, 0), 1)
        unsentMotion.x += dx * scale
        unsentMotion.y += dy * scale
        let x = Int32(unsentMotion.x.rounded(.towardZero)), y = Int32(unsentMotion.y.rounded(.towardZero))
        guard x != 0 || y != 0 else { return }
        unsentMotion.x -= CGFloat(x)
        unsentMotion.y -= CGFloat(y)
        InputDevice.pointer.send([(Linux.EV_REL, Linux.REL_X, x), (Linux.EV_REL, Linux.REL_Y, y)])
    }

    /// kCGEventUnacceleratedPointerMovementX and Y; SPIKE_RAW_MOTION=0 uses the accelerated deltas instead.
    private static let rawMotion = ProcessInfo.processInfo.environment["SPIKE_RAW_MOTION"] != "0"

    private static func axis(_ fraction: CGFloat) -> Int32 {
        Int32((min(max(fraction, 0), 1) * CGFloat(Linux.pointerMax)).rounded())
    }

    /// The pointer must come back even if the app dies while it is captured.
    private static func releaseOnExit() {
        atexit {
            CGAssociateMouseAndMouseCursorPosition(1)
            CGDisplayShowCursor(CGMainDisplayID())
        }
        for signal in [SIGTERM, SIGINT, SIGHUP, SIGQUIT, SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP, SIGFPE] {
            Darwin.signal(signal) { number in
                CGAssociateMouseAndMouseCursorPosition(1)
                CGDisplayShowCursor(CGMainDisplayID())
                Darwin.signal(number, SIG_DFL)
                raise(number)
            }
        }
    }

    static let blank = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)
}
