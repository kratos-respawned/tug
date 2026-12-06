import AppKit
import SwiftUI

struct LogText: NSViewRepresentable {
    let lines: [LogLine]
    let query: String
    @Binding var follows: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 12, height: 10)
        text.setAccessibilityLabel("Logs")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.watch(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onFollowChange = { follows = $0 }
        context.coordinator.show(lines, query: query, in: scroll, follows: follows)
    }

    func makeCoordinator() -> LogRenderer { LogRenderer() }
}

final class LogRenderer: NSObject {
    var onFollowChange: (Bool) -> Void = { _ in }
    private var shownQuery = ""
    private var firstID: Int?
    private var lastID: Int?
    private var isScrollingByCode = false

    private let colorCodes = /\u{1B}\[[0-9;]*m/

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM dd HH:mm:ss"
        return formatter
    }()

    private let font = NSFont(name: "JetBrains Mono", size: 11.5) ?? .monospacedSystemFont(ofSize: 11.5, weight: .regular)
    private lazy var paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.headIndent = font.maximumAdvancement.width * CGFloat(timeWidth)
        return style
    }()
    private let timeWidth = "Dec 06 15:59:12   ".count

    func watch(_ scroll: NSScrollView) {
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
    }

    func show(_ lines: [LogLine], query: String, in scroll: NSScrollView, follows: Bool) {
        guard let storage = (scroll.documentView as? NSTextView)?.textStorage else { return }
        let canAppend = query == shownQuery && lines.first?.id == firstID && lastID.map { last in lines.contains { $0.id == last } } != false
        let fresh = canAppend ? lines.drop { $0.id <= (lastID ?? -1) } : lines[...]
        let text = NSMutableAttributedString()
        for line in fresh where query.isEmpty || line.text.localizedCaseInsensitiveContains(query) {
            text.append(render(line, query: query))
        }
        storage.beginEditing()
        if canAppend { storage.append(text) } else { storage.setAttributedString(text) }
        storage.endEditing()
        shownQuery = query
        firstID = lines.first?.id
        lastID = lines.last?.id
        if follows, !fresh.isEmpty || !canAppend {
            isScrollingByCode = true
            scroll.documentView?.scrollToEndOfDocument(nil)
            isScrollingByCode = false
        }
    }

    @objc private func scrolled(_ notification: Notification) {
        guard !isScrollingByCode, let clip = notification.object as? NSClipView, let document = clip.documentView else { return }
        let atBottom = clip.bounds.maxY >= document.frame.height - 6
        onFollowChange(atBottom)
    }

    private func render(_ line: LogLine, query: String) -> NSAttributedString {
        let body = NSMutableAttributedString(string: Self.time.string(from: line.time) + "   ", attributes: [
            .font: font, .foregroundColor: NSColor(Theme.faint), .paragraphStyle: paragraph,
        ])
        let message = NSMutableAttributedString(string: line.text.replacing(colorCodes, with: "") + "\n", attributes: [
            .font: font, .foregroundColor: NSColor(line.isError ? Theme.accent : Theme.text), .paragraphStyle: paragraph,
        ])
        if !query.isEmpty {
            var searchRange = message.string.startIndex..<message.string.endIndex
            while let found = message.string.range(of: query, options: .caseInsensitive, range: searchRange) {
                message.addAttributes([.backgroundColor: NSColor(Theme.accent), .foregroundColor: NSColor.white],
                                      range: NSRange(found, in: message.string))
                searchRange = found.upperBound..<message.string.endIndex
            }
        }
        body.append(message)
        return body
    }
}
