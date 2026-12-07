import AppKit
import TugWire

// The Mac's input methods for a Linux text field. While the focused client has a text input enabled, key presses go
// through the key view's input context: what an input method composes is sent as text, the keys it leaves alone as
// keys. A character a key types plainly is still sent as that key, so the app sees typing as before.
@MainActor
final class InputMethod {
    var pressKey: (NSEvent, _ tap: Bool, _ surface: UInt32) -> Void = { _, _, _ in }
    var view: (UInt32) -> SurfaceView? = { _ in nil }
    private let send: (HostMessage, UInt32) -> Void
    private var textInput = TextInput(enabled: false, cursor: Rect(x: 0, y: 0, width: 0, height: 0))
    private var textSurface: UInt32 = 0
    private var handling: (event: NSEvent, view: SurfaceView)?
    private var marked = ""
    private var markedSelection = NSRange(location: 0, length: 0)
    // Committed since the cursor last moved some other way, so the ranges the input method asks about make sense.
    private var typed = ""

    init(send: @escaping (HostMessage, UInt32) -> Void) {
        self.send = send
    }

    func update(_ textInput: TextInput, surface: UInt32) {
        if !textInput.enabled || surface != textSurface { reset() }
        self.textInput = textInput
        textSurface = surface
    }

    func wants(_ event: NSEvent) -> Bool {
        textInput.enabled && (!marked.isEmpty || event.modifierFlags.isDisjoint(with: [.command, .control]))
    }

    func handle(_ event: NSEvent, in view: SurfaceView) {
        handling = (event, view)
        // Only the active app's context reaches the input method; keys made in code for an app in the back go as keys.
        let used = NSTextInputContext.current.map { $0 === view.inputContext && $0.handleEvent(event) } ?? false
        handling = nil
        if !used { pressKey(event, false, view.surface) }
    }

    // The pointer moved the cursor, or focus went elsewhere: composing ends with what it has.
    func reset() {
        if !marked.isEmpty {
            send(.textCommit(marked, replace: ""), textSurface)
            view(textSurface)?.inputContext?.discardMarkedText()
        }
        marked = ""
        typed = ""
    }

    func insert(_ text: String, replacing range: NSRange) {
        let replaced = typedText(from: range)
        if let (event, view) = handling, marked.isEmpty, replaced.isEmpty, text == event.characters,
           event.modifierFlags.isDisjoint(with: [.option, .command, .control]) {
            pressKey(event, true, view.surface)
        } else {
            send(.textCommit(text, replace: replaced), textSurface)
        }
        typed = String((typed.dropLast(replaced.count) + text).suffix(64))
        marked = ""
    }

    func mark(_ text: String, selected: NSRange) {
        guard text != marked || selected != markedSelection else { return }
        marked = text
        markedSelection = selected
        let utf16 = text.utf16
        func bytes(_ offset: Int) -> Int {
            let index = utf16.index(utf16.startIndex, offsetBy: min(max(offset, 0), utf16.count))
            return text[..<index].utf8.count
        }
        send(.textPreedit(Preedit(text: text, cursorBegin: bytes(selected.location), cursorEnd: bytes(selected.location + selected.length))),
             textSurface)
    }

    func unmark() {
        guard !marked.isEmpty else { return }
        insert(marked, replacing: NSRange(location: NSNotFound, length: 0))
    }

    func command() {
        guard let (event, view) = handling else { return }
        typed = ""
        pressKey(event, false, view.surface)
    }

    var hasMarkedText: Bool { !marked.isEmpty }
    var isEnabled: Bool { textInput.enabled }

    var selectedRange: NSRange {
        let start = typed.utf16.count
        return marked.isEmpty ? NSRange(location: start, length: 0)
            : NSRange(location: start + markedSelection.location, length: markedSelection.length)
    }

    var markedRange: NSRange {
        marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: typed.utf16.count, length: marked.utf16.count)
    }

    func text(in range: NSRange) -> NSAttributedString? {
        let whole = (typed + marked) as NSString
        let clipped = NSIntersectionRange(range, NSRange(location: 0, length: whole.length))
        return clipped.length > 0 ? NSAttributedString(string: whole.substring(with: clipped)) : nil
    }

    // The Linux cursor rectangle on the Mac screen, where the candidate window goes.
    var cursorOnScreen: NSRect {
        guard let view = view(textSurface), let window = view.window else { return .zero }
        let cursor = textInput.cursor
        let local = NSRect(x: Double(cursor.x) - view.offset.x, y: Double(cursor.y) - view.offset.y,
                           width: Double(cursor.width), height: Double(cursor.height))
        return window.convertToScreen(view.convert(local, to: nil))
    }

    private func typedText(from range: NSRange) -> String {
        let utf16 = typed.utf16
        guard range.location != NSNotFound, range.location < utf16.count else { return "" }
        return String(typed[utf16.index(utf16.startIndex, offsetBy: range.location)...])
    }
}

extension SurfaceView: @preconcurrency NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        input.method.insert(Self.plain(string), replacing: replacementRange)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        input.method.mark(Self.plain(string), selected: selectedRange)
    }

    func unmarkText() { input.method.unmark() }
    func selectedRange() -> NSRange { input.method.selectedRange }
    func markedRange() -> NSRange { input.method.markedRange }
    func hasMarkedText() -> Bool { input.method.hasMarkedText }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    override func doCommand(by selector: Selector) { input.method.command() }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        input.method.text(in: range)
    }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        input.method.cursorOnScreen
    }

    private static func plain(_ string: Any) -> String {
        (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }
}
