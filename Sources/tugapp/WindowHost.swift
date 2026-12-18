import AppKit
import TugWire

// The Mac windows of one session: a window per toplevel, a borderless child panel per popup.
@MainActor
final class WindowHost {
    private(set) var toplevels: [UInt32: Toplevel] = [:]
    private(set) var popups: [UInt32: Popup] = [:]
    private let input: Input
    private let measurements: Measurements
    private let send: (HostMessage, UInt32) -> Void
    var lastToplevelRemoved: () -> Void = {}

    init(input: Input, measurements: Measurements, send: @escaping (HostMessage, UInt32) -> Void) {
        self.input = input
        self.measurements = measurements
        self.send = send
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, !(event.window is PopupPanel), let root = grabbingPopup else { return event }
            dismiss(root)
            return event.window?.contentView?.hitTest(event.locationInWindow) is SurfaceView ? nil : event
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, let root = self.grabbingPopup { self.dismiss(root) }
            }
        }
    }

    func handle(_ message: GuestMessage, surface: UInt32) {
        switch message {
        case .toplevel(let fields):
            toplevels[surface] = Toplevel(id: surface, fields: fields, input: input, send: send)
        case .update(let fields):
            toplevels[surface]?.update(fields)
        case .popup(let placement):
            if let popup = popups[surface] {
                popup.placement = placement
                place(popup)
            } else {
                popups[surface] = Popup(id: surface, placement: placement, input: input) { [send] in send(.frameDone, surface) }
            }
        case .remove:
            remove(surface)
        case .cursor(let shape):
            input.cursors.use(shape: shape)
        case .cursorImage(let image):
            input.cursors.use(image)
        case .moveRequest:
            toplevels[surface]?.moveWithPointer()
        case .resizeRequest(let edges):
            toplevels[surface]?.resizeWithPointer(edges: edges)
        case .stateRequest(let state):
            toplevels[surface]?.apply(state: state)
        default:
            break
        }
    }

    func show(_ picture: Picture, surface: UInt32) {
        if let toplevel = toplevels[surface] {
            toplevel.show(picture, placeNear: placementAnchor(for: toplevel))
        } else if let popup = popups[surface] {
            popup.view.show(picture)
            if !popup.panel.isVisible { place(popup) }
            popup.pacer.framePresented()
        } else {
            return
        }
        measurements.framePresented(surface: surface)
    }

    func removeAll() {
        for id in Array(popups.keys) + Array(toplevels.keys) { remove(id) }
    }

    // The top-left of a surface's buffer on the Mac screen, with y growing upwards as AppKit counts.
    func surfaceOrigin(_ surface: UInt32) -> CGPoint? {
        if let toplevel = toplevels[surface] { return toplevel.surfaceOrigin }
        guard let panel = popups[surface]?.panel else { return nil }
        return CGPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    func window(of surface: UInt32) -> NSWindow? {
        toplevels[surface]?.window ?? popups[surface]?.panel
    }

    private func place(_ popup: Popup) {
        guard let origin = surfaceOrigin(popup.placement.parent), let parent = window(of: popup.placement.parent) else { return }
        let placement = popup.placement
        popup.panel.setFrame(NSRect(x: origin.x + Double(placement.x), y: origin.y - Double(placement.y + placement.height),
                                    width: Double(placement.width), height: Double(placement.height)), display: true)
        if popup.panel.parent == nil { parent.addChildWindow(popup.panel, ordered: .above) }
        popup.panel.orderFront(nil)
    }

    private var grabbingPopup: UInt32? {
        popups.values.filter { $0.placement.grab && $0.panel.isVisible && toplevels[$0.placement.parent] != nil }.map(\.id).min()
    }

    private func dismiss(_ root: UInt32) {
        for id in popupChain(from: root) { popups[id]?.panel.orderOut(nil) }
        send(.popupDismiss, root)
    }

    private func popupChain(from root: UInt32) -> [UInt32] {
        [root] + popups.values.filter { $0.placement.parent == root }.flatMap { popupChain(from: $0.id) }
    }

    private func remove(_ surface: UInt32) {
        if let popup = popups.removeValue(forKey: surface) {
            popup.close()
        } else if let toplevel = toplevels.removeValue(forKey: surface) {
            for popup in popups.values where popup.placement.parent == surface { remove(popup.id) }
            toplevel.close()
            if toplevels.isEmpty { lastToplevelRemoved() }
        }
    }

    // Dialogs open over their parent, other windows cascade from the newest one.
    private func placementAnchor(for toplevel: Toplevel) -> Toplevel.Anchor {
        if let parent = toplevel.fields.parent.flatMap({ toplevels[$0] }), parent.window.isVisible { return .over(parent.window) }
        let shown = toplevels.values.filter { $0 !== toplevel && $0.window.isVisible }.max { $0.id < $1.id }
        return shown.map { .after($0.window) } ?? .centred
    }
}

final class ToplevelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // performClose refuses a window with no close button, as when the app draws its own frame, like Android's.
    @objc func askAppToClose(_ sender: Any?) {
        _ = delegate?.windowShouldClose?(self)
    }
}

final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class Popup {
    let id: UInt32
    var placement: PopupPlacement
    let panel = PopupPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    let view: SurfaceView
    let pacer: FramePacer

    init(id: UInt32, placement: PopupPlacement, input: Input, frameDone: @escaping () -> Void) {
        self.id = id
        self.placement = placement
        view = SurfaceView(surface: id, input: input)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        pacer = FramePacer(view: view, window: panel, frameDone: frameDone)
    }

    func close() {
        pacer.stop()
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

@MainActor
final class Toplevel: NSObject, NSWindowDelegate {
    enum Anchor {
        case centred
        case after(NSWindow)
        case over(NSWindow)
    }

    let id: UInt32
    let window: ToplevelWindow
    let view: SurfaceView
    private(set) var fields: WindowFields
    private var pacer: FramePacer!
    private let input: Input
    private let send: (HostMessage, UInt32) -> Void
    private var sentConfigure: Configure?
    private var wantedConfigure: Configure?
    private var waitingForAnswer = false
    private var fittingToApp = false
    private var resizingForApp = false
    private var sentOutput: Output?
    // An Android window shows the app's whole fixed-size display, scaled to the window; Linux apps are sized by the window.
    private var scaledAppSize: CGSize?
    var resizingByScript = false

    init(id: UInt32, fields: WindowFields, input: Input, send: @escaping (HostMessage, UInt32) -> Void) {
        self.id = id
        self.fields = fields
        self.input = input
        self.send = send
        let titled = fields.decoration == .server || fields.isAndroid
        let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable] : [.borderless, .miniaturizable, .resizable]
        window = ToplevelWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: true)
        view = SurfaceView(surface: id, input: input)
        super.init()
        window.contentView = view
        window.makeFirstResponder(view)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.collectionBehavior = fields.isAndroid ? [.fullScreenNone, .managed] : [.fullScreenPrimary, .managed]
        window.tabbingMode = .disallowed
        if !titled {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
        }
        pacer = FramePacer(view: view, window: window) { send(.frameDone, id) }
        update(fields)
    }

    func update(_ change: WindowFields) {
        fields.apply(change)
        window.title = fields.title ?? ""
        if let geometry = fields.geometry { view.offset = CGPoint(x: geometry.x, y: geometry.y) }
        guard !fields.isAndroid else { return }
        window.contentMinSize = NSSize(width: max(fields.minWidth ?? 0, 1), height: max(fields.minHeight ?? 0, 1))
        let maxWidth = fields.maxWidth ?? 0, maxHeight = fields.maxHeight ?? 0
        window.contentMaxSize = NSSize(width: maxWidth > 0 ? Double(maxWidth) : .greatestFiniteMagnitude,
                                       height: maxHeight > 0 ? Double(maxHeight) : .greatestFiniteMagnitude)
    }

    func show(_ picture: Picture, placeNear anchor: Anchor) {
        view.show(picture)
        let firstFrame = !window.isVisible && !window.isMiniaturized
        let size = appSize(picture)
        // Frames drawn for an older size can still arrive after a configure; only one at the size asked for answers it.
        let answersConfigure = sentConfigure.map { size == CGSize(width: $0.width, height: $0.height) } ?? true
        if waitingForAnswer && answersConfigure { waitingForAnswer = false }
        if let wantedConfigure, !waitingForAnswer {
            sendConfigure(wantedConfigure)
        } else if !waitingForAnswer && !isUserResizing && !isFullScreen {
            fitToApp(size)
        }
        if firstFrame { appear(anchor) }
        pacer.framePresented()
    }

    func close() {
        pacer.stop()
        window.delegate = nil
        window.orderOut(nil)
        window.close()
    }

    var surfaceOrigin: CGPoint {
        let content = window.contentRect(forFrameRect: window.frame)
        return CGPoint(x: content.minX - view.offset.x, y: content.maxY + view.offset.y)
    }

    func moveWithPointer() {
        guard input.isLeftButtonHeld, let press = input.lastPress, press.window === window else { return }
        window.performDrag(with: press)
        releaseButtonTakenByWindow()
    }

    func resizeWithPointer(edges: String) {
        guard input.isLeftButtonHeld, let press = input.lastPress, press.window === window else { return }
        let start = window.convertPoint(toScreen: press.locationInWindow), startFrame = window.frame
        resizingForApp = true
        requestConfigure()
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) { [self] event, stop in
            guard let event, event.type == .leftMouseDragged else {
                stop.pointee = true
                return
            }
            let now = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrame(Self.frame(startFrame, resizedBy: CGSize(width: now.x - start.x, height: now.y - start.y), edges: edges,
                                       limits: (window.minSize, window.maxSize)), display: true)
        }
        resizingForApp = false
        requestConfigure()
        releaseButtonTakenByWindow()
    }

    // The window's own move and resize loops take the mouse-up, which the app still waits for.
    private func releaseButtonTakenByWindow() {
        if input.isLeftButtonHeld { input.click(Evdev.leftButton, pressed: false, on: id) }
    }

    func apply(state: String) {
        switch state {
        case "maximized" where !window.isZoomed, "unmaximized" where window.isZoomed: window.zoom(nil)
        case "fullscreen" where !isFullScreen, "unfullscreen" where isFullScreen: window.toggleFullScreen(nil)
        case "minimized": window.miniaturize(nil)
        default: break
        }
        requestConfigure()
    }

    func requestConfigure() {
        let size = scaledAppSize ?? view.bounds.size
        let configure = Configure(width: Int(size.width.rounded()), height: Int(size.height.rounded()), states: states)
        guard !waitingForAnswer else {
            wantedConfigure = configure
            return
        }
        sendConfigure(configure)
    }

    private func sendConfigure(_ configure: Configure) {
        wantedConfigure = nil
        guard configure != sentConfigure else { return }
        sentConfigure = configure
        waitingForAnswer = true
        send(.configure(configure), id)
        // An app that keeps another size, or does not redraw, must not freeze the sizes that follow.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, waitingForAnswer, sentConfigure == configure else { return }
            waitingForAnswer = false
            if let wantedConfigure { sendConfigure(wantedConfigure) }
        }
    }

    private var states: [String] {
        var states: [String] = []
        if isFullScreen { states.append("fullscreen") } else if window.isZoomed { states.append("maximized") }
        if isUserResizing { states.append("resizing") }
        if window.isKeyWindow { states.append("activated") }
        return states
    }

    private var isFullScreen: Bool { window.styleMask.contains(.fullScreen) }
    private var isUserResizing: Bool { window.inLiveResize || resizingForApp || resizingByScript }

    private func appSize(_ picture: Picture) -> CGSize {
        fields.geometry.map { CGSize(width: $0.width, height: $0.height) } ?? picture.pointSize
    }

    private func fitToApp(_ size: CGSize) {
        if fields.isAndroid && scaledAppSize != size { scaleToScreen(size) }
        let shown = CGSize(width: (size.width * view.zoom).rounded(), height: (size.height * view.zoom).rounded())
        guard window.contentRect(forFrameRect: window.frame).size != shown else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: shown))
        frame.origin = CGPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        fittingToApp = true
        window.setFrame(frame, display: false)
        fittingToApp = false
    }

    func scaleToScreen(_ size: CGSize) {
        scaledAppSize = size
        window.contentAspectRatio = size
        window.contentMaxSize = size
        window.contentMinSize = CGSize(width: size.width / 4, height: size.height / 4)
        view.zoom = Self.zoom(showing: size, in: room)
    }

    // The content area the window's screen leaves below the title bar, less a margin all round.
    private var room: CGSize {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return CGSize(width: Double.infinity, height: .infinity) }
        let titleBar = window.frameRect(forContentRect: .zero).height, margin = 16.0
        return CGSize(width: visible.width - 2 * margin, height: visible.height - titleBar - 2 * margin)
    }

    static func zoom(showing size: CGSize, in room: CGSize) -> Double {
        min(1, room.width / size.width, room.height / size.height)
    }

    private func appear(_ anchor: Anchor) {
        switch anchor {
        case .centred: window.center()
        case .after(let previous): window.setFrameTopLeftPoint(window.cascadeTopLeft(from: CGPoint(x: previous.frame.minX, y: previous.frame.maxY)))
        case .over(let parent):
            window.setFrameOrigin(CGPoint(x: parent.frame.midX - window.frame.width / 2, y: parent.frame.midY - window.frame.height / 2))
        }
        window.makeKeyAndOrderFront(nil)
        for state in fields.states ?? [] { apply(state: state) }
        sendOutput()
    }

    private func sendOutput() {
        guard window.isVisible, let screen = window.screen else { return }
        let origin = surfaceOrigin, visible = screen.visibleFrame
        let output = Output(scale: screen.backingScaleFactor,
                            usable: Rect(x: Int((visible.minX - origin.x).rounded()), y: Int((origin.y - visible.maxY).rounded()),
                                         width: Int(visible.width), height: Int(visible.height)))
        guard output != sentOutput else { return }
        sentOutput = output
        send(.output(output), id)
    }

    private static func frame(_ start: NSRect, resizedBy delta: CGSize, edges: String, limits: (min: NSSize, max: NSSize)) -> NSRect {
        var frame = start
        func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(max(value, low), high) }
        if edges.contains("right") { frame.size.width = clamp(start.width + delta.width, limits.min.width, limits.max.width) }
        if edges.contains("left") {
            frame.size.width = clamp(start.width - delta.width, limits.min.width, limits.max.width)
            frame.origin.x = start.maxX - frame.width
        }
        if edges.contains("bottom") {
            frame.size.height = clamp(start.height - delta.height, limits.min.height, limits.max.height)
            frame.origin.y = start.maxY - frame.height
        }
        if edges.contains("top") { frame.size.height = clamp(start.height + delta.height, limits.min.height, limits.max.height) }
        return frame
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        send(.close, id)
        return false
    }

    func windowDidResize(_ notification: Notification) {
        if let scaledAppSize {
            let content = window.contentRect(forFrameRect: window.frame).size
            view.zoom = Self.zoom(showing: scaledAppSize, in: content)
        }
        sendOutput()
        if !fittingToApp { requestConfigure() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        input.focusChanged(id, focused: true)
        requestConfigure()
    }

    func windowDidResignKey(_ notification: Notification) {
        input.focusChanged(id, focused: false)
        requestConfigure()
    }

    func windowWillStartLiveResize(_ notification: Notification) { requestConfigure() }
    func windowDidEndLiveResize(_ notification: Notification) { requestConfigure() }
    func windowDidEnterFullScreen(_ notification: Notification) { requestConfigure() }
    func windowDidExitFullScreen(_ notification: Notification) { requestConfigure() }
    func windowDidMove(_ notification: Notification) { sendOutput() }
    func windowDidChangeScreen(_ notification: Notification) {
        sendOutput()
        guard let scaledAppSize, !isUserResizing else { return }
        view.zoom = min(view.zoom, Self.zoom(showing: scaledAppSize, in: room))
        fitToApp(scaledAppSize)
    }
    func windowDidChangeBackingProperties(_ notification: Notification) { sendOutput() }
}

extension WindowFields {
    var isAndroid: Bool { appId?.hasPrefix("waydroid.") == true }
}
