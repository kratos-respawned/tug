import SwiftUI
import TugCore

struct SettingsPane: View {
    let engine: any Engine

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                SettingGroup("Resources") {
                    SettingRow("CPUs", detail: "Cores the VM may use") {
                        Stepper(value: binding(\.cpus), in: 1...12) {
                            Text("\(engine.settings.cpus)").font(Theme.mono(12)).monospacedDigit().frame(width: 24, alignment: .trailing)
                        }
                    }
                    SettingRow("Memory limit", detail: "The VM gives unused memory back to the Mac") {
                        HStack(spacing: 10) {
                            Slider(value: Binding(get: { Double(engine.settings.memoryGiB) }, set: { engine.settings.memoryGiB = Int($0) }),
                                   in: 2...32, step: 1)
                                .frame(width: 180)
                                .accessibilityLabel("Memory limit")
                            Text("\(engine.settings.memoryGiB) GB").font(Theme.mono(12)).monospacedDigit().frame(width: 46, alignment: .trailing)
                        }
                    }
                    SettingRow("Idle stop", detail: "Stop the VM after this long with nothing running") {
                        Picker("Idle stop", selection: binding(\.idleStopSeconds)) {
                            ForEach(idleStopChoices, id: \.self) { Text(Self.duration($0)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                SettingGroup("x86 images", footnote: "A container can pick its own with the label tug.x86=qemu.") {
                    SettingRow("Translator", detail: "FEX is 2 to 8 times faster; QEMU runs Java 21 and .NET 8 reliably") {
                        Picker("Translator", selection: binding(\.translator)) {
                            ForEach(Translator.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                SettingGroup("Network") {
                    SettingRow("Ports on all addresses", detail: "Off: published ports open on localhost only") {
                        Toggle("Ports on all addresses", isOn: binding(\.portsOnAllAddresses)).labelsHidden().toggleStyle(.switch)
                    }
                    SettingRow("Subnet", detail: "The /24 the VM network uses on the Mac") {
                        TextField("automatic", text: binding(\.subnet))
                            .textFieldStyle(.plain)
                            .font(Theme.mono(12))
                            .padding(.horizontal, 8)
                            .frame(width: 150, height: 26)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border))
                            .labelsHidden()
                    }
                }
                RestartNote(isWaiting: engine.settingsWaitForRestart)
                About(isDemo: engine.isDemo)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .navigationTitle("Settings")
        .navigationSubtitle((Paths.settings.path as NSString).abbreviatingWithTildeInPath)
    }

    private var idleStopChoices: [Int] {
        Set([30, 60, 300, 900, engine.settings.idleStopSeconds]).sorted()
    }

    private static func duration(_ seconds: Int) -> String {
        seconds < 60 ? Format.count(seconds, "second") : seconds % 60 == 0 ? Format.count(seconds / 60, "minute") : "\(seconds) seconds"
    }

    private func binding<Value>(_ key: WritableKeyPath<EngineSettings, Value>) -> Binding<Value> {
        Binding(get: { engine.settings[keyPath: key] }, set: { engine.settings[keyPath: key] = $0 })
    }
}

struct SettingGroup<Rows: View>: View {
    let title: String
    var footnote: String?
    @ViewBuilder let rows: Rows

    init(_ title: String, footnote: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.footnote = footnote
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption(title).padding(.bottom, 8)
            Hairline()
            rows
            if let footnote {
                Text(footnote).font(Theme.mono(11)).foregroundStyle(Tone.faint).padding(.top, 10)
            }
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let control: Control

    init(_ title: String, detail: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.mono(12, .bold)).foregroundStyle(Tone.text)
                Text(detail).font(Theme.mono(11)).foregroundStyle(Tone.muted)
            }
            Spacer(minLength: 20)
            control
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .contain)
    }
}

private struct RestartNote: View {
    let isWaiting: Bool

    var body: some View {
        Text(isWaiting ? "Saved. The engine uses these after it stops and starts again." : "Changes apply the next time the engine starts.")
            .font(Theme.mono(11))
            .foregroundStyle(isWaiting ? Theme.accent : Theme.faint)
            .padding(.top, -20)
    }
}

private struct About: View {
    let isDemo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Caption("About").padding(.bottom, 8)
            Hairline()
            HStack(alignment: .top, spacing: 18) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tug").font(Theme.mono(15, .bold))
                    Text("Docker on macOS in a small Linux VM, with a clock for every container.")
                        .font(Theme.mono(11))
                        .foregroundStyle(Tone.muted)
                    Text(isDemo ? "Prototype 0.1  /  demo data, no engine attached" : "0.1  /  engine at \((Paths.home.path as NSString).abbreviatingWithTildeInPath)")
                        .font(Theme.mono(11))
                        .foregroundStyle(Tone.faint)
                }
            }
            .padding(.top, 16)
        }
    }
}
