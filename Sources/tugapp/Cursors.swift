import AppKit
import TugWire

// The session's pointer shape, as the app last set it.
@MainActor
final class Cursors {
    private(set) var current = NSCursor.arrow

    func use(shape: String) {
        current = Self.named[shape] ?? .arrow
        showIfInside()
    }

    func use(_ image: CursorImage) {
        // NSBitmapImageRep ignores .thirtyTwoBitLittleEndian and reads Wayland's ARGB8888 bytes as ARGB, so Core Graphics reads them.
        guard let provider = CGDataProvider(data: image.pixels as CFData),
              let bitmap = CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                   bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                                       | CGImageAlphaInfo.premultipliedFirst.rawValue),
                                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return }
        let picture = NSImage(cgImage: bitmap, size: NSSize(width: Double(image.width) / image.scale, height: Double(image.height) / image.scale))
        current = NSCursor(image: picture, hotSpot: NSPoint(x: Double(image.hotX) / image.scale, y: Double(image.hotY) / image.scale))
        showIfInside()
    }

    private func showIfInside() {
        let location = NSEvent.mouseLocation
        if NSApp.windows.contains(where: { $0.isVisible && $0.frame.contains(location) }) { current.set() }
    }

    private static let named: [String: NSCursor] = [
        "default": .arrow, "context-menu": .contextualMenu, "pointer": .pointingHand, "text": .iBeam,
        "vertical-text": .iBeamCursorForVerticalLayout, "crosshair": .crosshair, "cell": .crosshair, "alias": .dragLink,
        "copy": .dragCopy, "move": .openHand, "all-scroll": .openHand, "grab": .openHand, "grabbing": .closedHand,
        "no-drop": .operationNotAllowed, "not-allowed": .operationNotAllowed,
        "e-resize": .frameResize(position: .right, directions: .all), "w-resize": .frameResize(position: .left, directions: .all),
        "n-resize": .frameResize(position: .top, directions: .all), "s-resize": .frameResize(position: .bottom, directions: .all),
        "ne-resize": .frameResize(position: .topRight, directions: .all), "nw-resize": .frameResize(position: .topLeft, directions: .all),
        "se-resize": .frameResize(position: .bottomRight, directions: .all), "sw-resize": .frameResize(position: .bottomLeft, directions: .all),
        "ew-resize": .resizeLeftRight, "ns-resize": .resizeUpDown, "nesw-resize": .frameResize(position: .topRight, directions: .all),
        "nwse-resize": .frameResize(position: .topLeft, directions: .all), "col-resize": .columnResize, "row-resize": .rowResize,
        "zoom-in": .zoomIn, "zoom-out": .zoomOut, "none": NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero),
    ]
}
