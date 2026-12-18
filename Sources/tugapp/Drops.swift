import AppKit
import TugWire

// Files and text dragged from the Mac into a Linux window. Files go as text/uri-list, and only from /Users, the one
// folder the VM shares; a drag with any other file is refused before the guest hears of it. APKs dropped on an
// Android window are installed instead: Android's windows take no drops.
@MainActor
final class Drops {
    nonisolated static let types: [NSPasteboard.PasteboardType] = [.fileURL, .string]
    private let send: (HostMessage, UInt32) -> Void
    private var surface: UInt32?
    // What the window under the drag last said; nil until it answers, which takes a moment.
    private var accepted: Bool?
    private var apks: [URL] = []
    var isAndroid: (UInt32) -> Bool = { _ in false }
    var install: ([URL]) -> Void = { _ in }

    init(send: @escaping (HostMessage, UInt32) -> Void) {
        self.send = send
    }

    func entered(_ info: NSDraggingInfo, in view: SurfaceView) -> NSDragOperation {
        apks = isAndroid(view.surface) ? Self.apks(on: info.draggingPasteboard) : []
        guard apks.isEmpty else { return .copy }
        guard let data = Self.data(on: info.draggingPasteboard) else { return [] }
        let point = view.surfacePoint(inWindow: info.draggingLocation)
        surface = view.surface
        accepted = nil
        send(.dragEnter(x: point.x, y: point.y, data: data), view.surface)
        return .copy
    }

    func moved(_ info: NSDraggingInfo, in view: SurfaceView) -> NSDragOperation {
        guard apks.isEmpty else { return .copy }
        guard surface != nil else { return [] }
        let point = view.surfacePoint(inWindow: info.draggingLocation)
        surface = view.surface
        send(.dragMotion(x: point.x, y: point.y), view.surface)
        return accepted == false ? [] : .copy
    }

    func left(_ view: SurfaceView) {
        apks = []
        guard let surface, surface == view.surface else { return }
        self.surface = nil
        send(.dragLeave, surface)
    }

    func dropped(on view: SurfaceView) -> Bool {
        if !apks.isEmpty {
            install(apks)
            apks = []
            return true
        }
        guard let surface else { return false }
        self.surface = nil
        send(.drop, surface)
        return accepted != false
    }

    func status(accepted: Bool) {
        self.accepted = accepted
    }

    // Empty unless every file dragged is an APK in /Users.
    nonisolated static func apks(on pasteboard: NSPasteboard) -> [URL] {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let apks = files.map(\.standardizedFileURL).filter { $0.pathExtension.lowercased() == "apk" && $0.path.hasPrefix("/Users/") }
        return apks.count == files.count ? apks : []
    }

    // nil when the drag holds a file outside /Users, or nothing a Linux app could take.
    nonisolated static func data(on pasteboard: NSPasteboard) -> [String: String]? {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty {
            guard files.allSatisfy({ $0.standardizedFileURL.path.hasPrefix("/Users/") }) else { return nil }
            return [ClipboardMessage.filesType: files.map { $0.standardizedFileURL.absoluteString + "\r\n" }.joined()]
        }
        guard let text = pasteboard.string(forType: .string) else { return nil }
        return Dictionary(uniqueKeysWithValues: ClipboardMessage.textTypes.map { ($0, text) })
    }
}
