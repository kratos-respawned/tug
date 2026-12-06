import SwiftUI

struct LogsTab: View {
    let container: Container
    let engine: any Engine
    let findRequests: Int
    @State private var lines: [LogLine] = []
    @State private var query = ""
    @State private var follows = true
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SearchField(text: $query, prompt: "Search logs", isFocused: $searching)
                    .frame(maxWidth: 280)
                if !query.isEmpty {
                    Text(matchCount == 1 ? "1 match" : "\(matchCount) matches")
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(Format.count(lines.count, "line"))
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.faint)
                Button { follows.toggle() } label: {
                    Label("Follow", systemImage: "arrow.down.to.line").labelStyle(.titleAndIcon)
                }
                .buttonStyle(FlatButtonStyle(kind: follows ? .primary : .plain))
                .help(follows ? "Stop keeping the newest line in view" : "Keep the newest line in view")
                .accessibilityValue(follows ? "On" : "Off")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            Hairline()
            LogText(lines: lines, query: query, follows: $follows)
        }
        .task(id: container.id) {
            lines = []
            for await batch in engine.logs(of: container.id) {
                lines.append(contentsOf: batch)
                if lines.count > 6_000 { lines.removeFirst(lines.count - 5_000) }
            }
        }
        .onChange(of: findRequests) { searching = true }
        .onAppear { if findRequests > 0 { searching = true } }
    }

    private var matchCount: Int {
        lines.count { $0.text.localizedCaseInsensitiveContains(query) }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.muted)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.mono(12))
                .focused(isFocused)
                .onKeyPress(.escape) { text = ""; return .handled }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isFocused.wrappedValue ? Theme.accent : Theme.border))
    }
}
