import Foundation
import Testing
import TugCore
@testable import Tug

struct AndroidAppsTests {
    @Test func `an instance lists only its Android launchers, under the names Android gives them`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tug-apps-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try launcher("Files", machine: "android", android: true, in: folder)
        try launcher("Files (pixel)", machine: "pixel", android: true, in: folder)
        try launcher("Settings (pixel)", machine: "pixel", android: true, in: folder)
        try launcher("Notes (draft) (pixel)", machine: "pixel", android: true, in: folder)
        try launcher("Foot", machine: "pixel", android: false, in: folder)

        let apps = AndroidApp.installed(in: folder)

        #expect(apps.filter { $0.instance == "android" }.map(\.name) == ["Files"])
        #expect(apps.filter { $0.instance == "pixel" }.map(\.name) == ["Files", "Notes (draft)", "Settings"])
        #expect(apps.allSatisfy { $0.launcher.lastPathComponent.hasSuffix(".app") })
    }

    private func launcher(_ name: String, machine: String, android: Bool, in folder: URL) throws {
        let contents = folder.appending(path: "\(name).app/Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info: [String: Any] = [AppLauncher.machineKey: machine, AppLauncher.desktopKey: "com.example/.Main"]
        if android { info[AppLauncher.androidKey] = true }
        #expect((info as NSDictionary).write(to: contents.appending(path: "Info.plist"), atomically: true))
    }
}
