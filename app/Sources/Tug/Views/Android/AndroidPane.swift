import AppKit
import SwiftUI
import TugCore

struct AndroidPane: View {
    let engine: any Engine
    let navigation: Navigation
    @State private var selection: AndroidInstance.ID?
    @State private var isCreating = false
    @State private var deleting: AndroidInstance?

    var body: some View {
        content
            .navigationTitle("Android")
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem {
                    Button("New Android") { isCreating = true }
                        .buttonStyle(FlatButtonStyle(kind: .primary))
                        .help("Boot another Android with its own apps and data")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .sheet(isPresented: $isCreating) {
                NewAndroidSheet(engine: engine) { selection = $0 }
            }
            .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                presenting: deleting) { android in
                Button("Delete", role: .destructive) { commands.perform(.delete, on: android) }
            } message: { android in
                Text("Its apps and their data are erased, and its open app windows close. Files under /Users belong to the Mac and stay.")
            }
    }

    @ViewBuilder
    private var content: some View {
        let androids = engine.androids
        if androids.isEmpty {
            StateMessage(title: engine.state.isUp ? "No Android" : "Android stopped with the engine",
                         detail: "Android runs in Tug's VM, and each of its apps opens as its own Mac window. The first start downloads about 1 GB.") {
                Button("Start Android") {
                    engine.perform(AndroidAction.start, on: AndroidRequest.defaultName)
                    selection = AndroidRequest.defaultName
                }
                .buttonStyle(FlatButtonStyle(kind: .primary))
            }
        } else {
            SplitStack {
                AndroidTable(androids: androids, apps: engine.androidApps, selection: $selection, commands: commands)
            } bottom: {
                Group {
                    if let android = androids.first(where: { $0.id == selection }) {
                        AndroidDetail(android: android, apps: engine.androidApps.filter { $0.instance == android.id }, commands: commands)
                    } else {
                        Text("Select an Android to open its apps, or drop an APK on it to install one.")
                            .font(Theme.mono(11))
                            .foregroundStyle(Tone.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Theme.background)
            }
        }
    }

    private var commands: AndroidCommands {
        AndroidCommands(engine: engine, navigation: navigation, askToDelete: { deleting = $0 })
    }

    private var subtitle: String {
        let androids = engine.androids
        guard !androids.isEmpty else { return "" }
        return "\(androids.filter { $0.state == .running }.count) running, \(androids.count) in all"
    }
}

private struct AndroidTable: View {
    let androids: [AndroidInstance]
    let apps: [AndroidApp]
    @Binding var selection: AndroidInstance.ID?
    let commands: AndroidCommands

    var body: some View {
        Table(androids, selection: $selection) {
            TableColumn("Name") { android in
                HStack(spacing: 8) {
                    StateDot(android: android.state)
                    Text(android.name)
                        .foregroundStyle(android.state == .running ? Tone.text : Tone.muted)
                        .truncationMode(.middle)
                        .help(android.name)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(android.name), \(android.state.title)")
            }
            .width(min: 140, ideal: 200)
            TableColumn("State") { android in Text(android.state.title.lowercased()).foregroundStyle(Tone.muted) }
                .width(min: 70, ideal: 90)
            TableColumn("adb") { android in Text(android.adbAddress ?? "none").foregroundStyle(Tone.muted).monospacedDigit() }
                .width(min: 110, ideal: 130)
            TableColumn("Apps") { android in
                Text(String(apps.count { $0.instance == android.id })).foregroundStyle(Tone.muted).monospacedDigit()
            }
            .width(min: 40, ideal: 60)
            .alignment(.trailing)
            TableColumn("Memory") { android in
                Text(android.memory.map(Format.bytes) ?? "").foregroundStyle(Tone.muted).monospacedDigit()
            }
            .width(min: 60, ideal: 80, max: 110)
            .alignment(.trailing)
        }
        .resourceTableStyle()
        .contextMenu(forSelectionType: AndroidInstance.ID.self) { ids in
            if let android = androids.first(where: { ids.contains($0.id) }) { AndroidMenu(android: android, commands: commands) }
        }
    }
}

private struct AndroidMenu: View {
    let android: AndroidInstance
    let commands: AndroidCommands

    var body: some View {
        switch android.state {
        case .running:
            Button("Freeze") { commands.perform(.freeze, on: android) }
            Button("Stop") { commands.perform(.stop, on: android) }
        case .frozen:
            Button("Thaw") { commands.perform(.thaw, on: android) }
            Button("Stop") { commands.perform(.stop, on: android) }
        default:
            Button("Start") { commands.perform(.start, on: android) }.disabled(android.state.isBusy)
        }
        if let address = android.adbAddress {
            Divider()
            Button("Copy adb Address") { commands.navigation.copy(address, saying: "Copied \(address)") }
        }
        Divider()
        Button("Delete…", role: .destructive) { commands.askToDelete(android) }.disabled(android.state.isBusy)
    }
}

struct AndroidCommands {
    let engine: any Engine
    let navigation: Navigation
    let askToDelete: (AndroidInstance) -> Void

    func perform(_ action: AndroidAction, on android: AndroidInstance) {
        engine.perform(action, on: android.id)
    }

    // The launcher's own way in: it boots the instance when it is stopped and hosts the app's windows.
    func open(_ app: AndroidApp) {
        guard !engine.isDemo else { return navigation.show("Demo: \(app.name) opens as its own Mac window here") }
        NSWorkspace.shared.openApplication(at: app.launcher, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            Task { @MainActor in navigation.show("Could not open \(app.name): \(error.localizedDescription)") }
        }
    }

    // Android installs only from the folders the VM shares, as for an APK dropped on an app's window.
    func install(_ files: [URL], on android: AndroidInstance) -> Bool {
        let apks = files.map(\.standardizedFileURL).filter { $0.pathExtension.lowercased() == "apk" && $0.path.hasPrefix("/Users/") }
        guard !apks.isEmpty, apks.count == files.count else {
            navigation.show("Drop APK files from your home folder")
            return false
        }
        engine.install(apks, on: android.id)
        let what = apks.count == 1 ? apks[0].lastPathComponent : Format.count(apks.count, "APK")
        navigation.show("Installing \(what) in \(android.name)")
        return true
    }
}

extension StateDot {
    init(android state: AndroidStatus) {
        look = switch state {
        case .running: .on
        case .frozen, .stopped: .off
        case .starting, .stopping, .freezing, .thawing, .deleting: .busy
        }
    }
}
