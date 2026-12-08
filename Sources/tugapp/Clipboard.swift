import AppKit
import TugWire

// The Mac pasteboard and the session's clipboard, both ways: text, HTML, PNG images and lists of files. Each side
// only says what it has; the data moves when something pastes it, and the Mac side's is read off the main thread.
@MainActor
final class Clipboard: NSObject, NSPasteboardItemDataProvider {
    var send: (HostMessage) -> Void = { _ in }
    private let pasteboard = NSPasteboard.general
    private var seenChangeCount = -1
    private var guestTypes: [String] = []
    // The guest answers requests in the order they were made.
    private var waiting: [(Data) -> Void] = []
    private let reads = DispatchQueue(label: "pasteboard reads")

    // Called when a window becomes key and before each key press, so a paste in the app sees what the Mac copied last.
    func offerMacClipboardIfChanged() {
        guard pasteboard.changeCount != seenChangeCount else { return }
        seenChangeCount = pasteboard.changeCount
        let types = Self.guestTypes(for: pasteboard)
        guard !types.isEmpty else { return }
        send(.clipboard(.offer(types)))
    }

    func handle(_ message: ClipboardMessage) {
        switch message {
        case .offer(let types):
            guestTypes = types
            if types.contains(ClipboardMessage.filesType) {
                request(ClipboardMessage.filesType) { [weak self] data in self?.copyFiles(data) }
            } else {
                offerToMac(types)
            }
        case .request(let type):
            reads.async {
                let data = Self.macData(for: type)
                DispatchQueue.main.async { MainActor.assumeIsolated { self.send(.clipboard(.data(type: type, bytes: data))) } }
            }
        case .data(_, let bytes):
            if !waiting.isEmpty { waiting.removeFirst()(bytes) }
        }
    }

    // A Mac app pastes what a Linux app copied.
    nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard let answer = MainActor.assumeIsolated({ fetch(type) }), !answer.isEmpty else { return }
        if type == .string {
            item.setString(String(decoding: answer, as: UTF8.self), forType: .string)
        } else {
            item.setData(answer, forType: type)
        }
    }

    // Asks the guest, and keeps the run loop turning while the bytes come, so frames and other messages go on.
    private func fetch(_ type: NSPasteboard.PasteboardType) -> Data? {
        guard let mime = guestType(for: type) else { return nil }
        var answer: Data?
        request(mime) { answer = $0 }
        let deadline = Date.now + 10
        while answer == nil, Date.now < deadline {
            RunLoop.current.run(mode: .default, before: .now + 0.01)
        }
        return answer
    }

    private func request(_ type: String, answer: @escaping (Data) -> Void) {
        waiting.append(answer)
        send(.clipboard(.request(type)))
    }

    private func guestType(for type: NSPasteboard.PasteboardType) -> String? {
        switch type {
        case .string: guestTypes.first { $0 == ClipboardMessage.textType } ?? guestTypes.first { $0.hasPrefix("text/plain") }
        case .html: guestTypes.first { $0 == ClipboardMessage.htmlType }
        case .png: guestTypes.first { $0 == ClipboardMessage.pngType }
        default: nil
        }
    }

    private func offerToMac(_ types: [String]) {
        guestTypes = types
        let offered = [NSPasteboard.PasteboardType.string, .html, .png].filter { guestType(for: $0) != nil }
        guard !offered.isEmpty else { return }
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: offered)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        seenChangeCount = pasteboard.changeCount
    }

    private func copyFiles(_ list: Data) {
        let files = String(decoding: list, as: UTF8.self).split(whereSeparator: \.isNewline)
            .compactMap { URL(string: String($0)) }.filter(\.isFileURL)
        guard !files.isEmpty else { return offerToMac(guestTypes) }
        pasteboard.clearContents()
        pasteboard.writeObjects(files as [NSURL])
        seenChangeCount = pasteboard.changeCount
    }

    private static func guestTypes(for pasteboard: NSPasteboard) -> [String] {
        let types = pasteboard.types ?? []
        var offered: [String] = []
        if Drops.data(on: pasteboard)?[ClipboardMessage.filesType] != nil { offered.append(ClipboardMessage.filesType) }
        if types.contains(.string) { offered += ClipboardMessage.textTypes }
        if types.contains(.html) { offered.append(ClipboardMessage.htmlType) }
        if types.contains(.png) || types.contains(.tiff) { offered.append(ClipboardMessage.pngType) }
        return offered
    }

    nonisolated private static func macData(for type: String) -> Data {
        let pasteboard = NSPasteboard.general
        switch type {
        case ClipboardMessage.filesType:
            return Data((Drops.data(on: pasteboard)?[type] ?? "").utf8)
        case ClipboardMessage.htmlType:
            return pasteboard.data(forType: .html) ?? Data()
        case ClipboardMessage.pngType:
            if let png = pasteboard.data(forType: .png) { return png }
            return pasteboard.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) } ?? Data()
        default:
            return Data((pasteboard.string(forType: .string) ?? "").utf8)
        }
    }
}
