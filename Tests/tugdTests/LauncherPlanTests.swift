import Foundation
import Testing
@testable import tugd

struct LauncherPlanTests {
    private static let folder = URL(filePath: "/Users/me/Applications/Tug Apps")

    private static func app(_ machine: String, _ id: String, _ name: String, icon: String? = nil) -> LinuxApp {
        LinuxApp(machine: machine, id: id, name: name, icon: icon)
    }

    private static func launcher(_ name: String, _ machine: String, _ id: String, icon: String = "", host: String = "1") -> ExistingLauncher {
        ExistingLauncher(bundle: folder.appending(path: "\(name).app"), machine: machine, id: id, icon: icon, host: host)
    }

    @Test func `the same app in two machines gets two names, and a name the user's own app has is left alone`() {
        let plan = LauncherPlan(apps: [Self.app("dev2", "gimp", "GIMP"), Self.app("dev", "gimp", "GIMP"), Self.app("dev", "notes", "Notes"),
                                       Self.app("dev", "files", "Files/Folders")],
                                existing: [], otherNames: ["Notes"], host: "1")
        #expect(plan.write.map(\.name) == ["Files-Folders", "GIMP", "Notes (dev)", "GIMP (dev2)"])
        #expect(plan.remove.isEmpty)
    }

    @Test func `a launcher keeps its name, and goes when its app or machine goes`() {
        let existing = [
            Self.launcher("GIMP (dev2)", "dev2", "gimp"),
            Self.launcher("Editor", "dev", "editor"),
            Self.launcher("Old Shell", "gone", "shell"),
            Self.launcher("Viewer", "dev", "viewer"),
        ]
        let apps = [Self.app("dev2", "gimp", "GIMP"), Self.app("dev", "editor", "Editor"), Self.app("dev", "viewer", "Image Viewer")]
        let plan = LauncherPlan(apps: apps, existing: existing, otherNames: [], host: "1")
        #expect(plan.write == [.init(app: apps[2], name: "Image Viewer", replacing: Self.folder.appending(path: "Viewer.app"))])
        #expect(plan.remove == [Self.folder.appending(path: "Old Shell.app")])
    }

    @Test func `a launcher is written again when its icon or the window host changes`() {
        let existing = [Self.launcher("GIMP", "dev", "gimp", icon: "/usr/share/icons/gimp.png"), Self.launcher("Editor", "dev", "editor", host: "0")]
        let apps = [Self.app("dev", "gimp", "GIMP", icon: "/usr/share/icons/gimp.svg"), Self.app("dev", "editor", "Editor")]
        let plan = LauncherPlan(apps: apps, existing: existing, otherNames: [], host: "1")
        #expect(plan.write.map(\.name) == ["Editor", "GIMP"])
        #expect(plan.write.map(\.replacing) == [existing[1].bundle, existing[0].bundle])
    }
}
