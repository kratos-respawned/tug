import AppKit
import TugWire

// Text both ways between the Mac pasteboard and the session's clipboard.
@MainActor
final class Clipboard {
    var send: (HostMessage) -> Void = { _ in }
    private let pasteboard = NSPasteboard.general
    private var seenChangeCount = -1

    // Called when a window becomes key and before each key press, so a paste in the app sees what the Mac copied last.
    func offerMacTextIfChanged() {
        guard pasteboard.changeCount != seenChangeCount else { return }
        seenChangeCount = pasteboard.changeCount
        guard pasteboard.string(forType: .string) != nil else { return }
        send(.clipboard(.offer(ClipboardMessage.textTypes)))
    }

    func handle(_ message: ClipboardMessage) {
        switch message {
        case .offer(let types):
            guard let type = types.first(where: { $0 == ClipboardMessage.textType }) ?? types.first(where: { $0.hasPrefix("text/plain") })
            else { return }
            send(.clipboard(.request(type)))
        case .request(let type):
            let text = pasteboard.string(forType: .string) ?? ""
            send(.clipboard(.data(type: type, bytes: Data(text.utf8))))
        case .data(_, let bytes):
            pasteboard.clearContents()
            pasteboard.setString(String(decoding: bytes, as: UTF8.self), forType: .string)
            seenChangeCount = pasteboard.changeCount
        }
    }
}
