import ImageIO
import SwiftUI

struct AndroidDetail: View {
    let android: AndroidInstance
    let apps: [AndroidApp]
    let commands: AndroidCommands
    @State private var isDropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            ScrollView {
                if apps.isEmpty {
                    Text(emptyNote)
                        .font(Theme.mono(11))
                        .foregroundStyle(Tone.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92, maximum: 110), spacing: 8)], spacing: 8) {
                        ForEach(apps) { app in AppTile(app: app) { commands.open(app) } }
                    }
                    .padding(14)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { files, _ in commands.install(files, on: android) } isTargeted: { isDropTarget = $0 }
            .id(android.id)
        }
    }

    private var emptyNote: String {
        switch android.state {
        case .running: "No apps yet. Drop an APK here to install one."
        case .starting: "Starting \(android.name). The first Android downloads about 1 GB; later ones boot in seconds."
        default: "\(android.name)'s apps show here once it has booted."
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StateDot(android: android.state)
            Text(android.name)
                .font(Theme.mono(14, .bold))
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Text(android.state.title.lowercased())
                .font(Theme.mono(11))
                .foregroundStyle(Theme.muted)
                .fixedSize()
            Text(android.adbAddress.map { "adb " + $0 } ?? "no adb port")
                .font(Theme.mono(11))
                .foregroundStyle(Tone.faint)
                .lineLimit(1)
                .textSelection(.enabled)
                .padding(.leading, 6)
            Spacer(minLength: 16)
            actions.fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            switch android.state {
            case .running, .frozen, .freezing, .thawing, .stopping, .deleting:
                Button("Stop") { commands.perform(.stop, on: android) }
                    .buttonStyle(FlatButtonStyle())
                    .disabled(android.state.isBusy)
            case .stopped, .starting:
                Button("Start") { commands.perform(.start, on: android) }
                    .buttonStyle(FlatButtonStyle(kind: .primary))
                    .disabled(android.state.isBusy)
            }
            if android.state == .frozen || android.state == .thawing {
                IconButton("Thaw", symbol: "sun.max") { commands.perform(.thaw, on: android) }
                    .disabled(android.state.isBusy)
            } else {
                IconButton("Freeze", symbol: "snowflake") {
                    commands.perform(.freeze, on: android)
                }
                .disabled(android.state != .running)
            }
            if let address = android.adbAddress {
                IconButton("Copy adb Address", symbol: "doc.on.doc") { commands.navigation.copy(address, saying: "Copied \(address)") }
            }
            IconButton("Delete", symbol: "trash") { commands.askToDelete(android) }
                .disabled(android.state.isBusy)
        }
    }
}

private struct AppTile: View {
    let app: AndroidApp
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                AppIcon(app: app)
                Text(app.name)
                    .font(Theme.mono(11))
                    .foregroundStyle(Tone.text)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .frame(height: 28, alignment: .top)
            }
            .padding(.top, 10)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .background(isHovered ? Theme.hover : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Open \(app.name)")
    }
}

private struct AppIcon: View {
    let app: AndroidApp
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable()
            } else {
                RoundedRectangle(cornerRadius: 11)
                    .fill(Theme.surface)
                    .strokeBorder(Theme.border)
                    .overlay {
                        Text(app.name.prefix(1).uppercased())
                            .font(Theme.mono(18, .bold))
                            .foregroundStyle(Tone.muted)
                    }
                    .padding(4)
            }
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
        .task(id: app.icon) { image = await Self.load(app.icon) }
    }

    @concurrent
    private static func load(_ icon: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(icon as CFURL, nil) else { return nil }
        let options = [kCGImageSourceThumbnailMaxPixelSize: 96, kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
