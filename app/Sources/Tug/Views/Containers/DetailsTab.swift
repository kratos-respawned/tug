import SwiftUI

struct DetailsTab: View {
    let container: Container
    let engine: any Engine

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Field("Image") { Value(container.image) }
                Field("Command") { Value(container.command) }
                Field("Created") { Value(container.created.formatted(date: .abbreviated, time: .shortened) + "  /  " + Format.age(container.created)) }
                Field("ID") { Value(container.id) }
                Field("Platform") { platform }
                if container.memoryLimit > 0 { Field("Memory limit") { Value(Format.bytes(container.memoryLimit)) } }
                Field("Ports") {
                    if container.ports.isEmpty { Value("None published", isMuted: true) }
                    ForEach(container.ports, id: \.self) { Value($0.mapping) }
                }
                Field("Mounts") {
                    if container.mounts.isEmpty { Value("None", isMuted: true) }
                    ForEach(container.mounts, id: \.self) { mount in
                        HStack(spacing: 8) {
                            Tag(text: mount.kind.rawValue)
                            Value("\(mount.source) → \(mount.target)\(mount.readOnly ? "  (read only)" : "")")
                        }
                    }
                }
                Field("Environment") { ForEach(container.environment, id: \.self) { Value($0) } }
                Field("Labels") {
                    if container.labels.isEmpty { Value("None", isMuted: true) }
                    ForEach(container.labels.sorted(by: { $0.key < $1.key }), id: \.key) { Value("\($0.key)=\($0.value)") }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var platform: some View {
        if case .x86(let running, _) = container.platform, !engine.canSwitchTranslator {
            VStack(alignment: .leading, spacing: 5) {
                Value("linux/amd64, translated by \(running.title)")
                Text("Chosen when the container was created, by its tug.x86 label or the engine's default")
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.faint)
            }
        } else if case .x86(let running, let next) = container.platform {
            VStack(alignment: .leading, spacing: 8) {
                Value("linux/amd64, translated by \(running.title)")
                HStack(spacing: 10) {
                    Picker("Translator", selection: Binding(get: { next }, set: { engine.setTranslator($0, for: container.id) })) {
                        ForEach(Translator.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Text(next == running ? "A change applies on the next start" : "\(next.title) from the next start, \(running.title) until then")
                        .font(Theme.mono(11))
                        .foregroundStyle(next == running ? Theme.faint : Theme.accent)
                }
            }
        } else {
            Value("linux/arm64, native")
        }
    }
}

private struct Field<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Caption(title).frame(width: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

private struct Value: View {
    let text: String
    var isMuted = false

    init(_ text: String, isMuted: Bool = false) {
        self.text = text
        self.isMuted = isMuted
    }

    var body: some View {
        Text(text)
            .font(Theme.mono(12))
            .foregroundStyle(isMuted ? Theme.faint : Theme.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}
