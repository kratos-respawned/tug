import AppKit
import CoreServices
import Foundation
import Synchronization
import TugCore
import UniformTypeIdentifiers

// A Mac launcher for each app in a machine (research/linux-gui-plan.md, 2.6): Tug Apps/<Name>.app, a clone of the window
// host with the app's name and icon, ad hoc signed under a bundle id that stays the same, so Spotlight and the Dock find it.
final class AppShims: Sendable {
    private let agent: GuestAgent
    private let apps = Mutex<[LinuxApp]>([])

    init(agent: GuestAgent) {
        self.agent = agent
    }

    func watch() {
        Task {
            do {
                let connection = try AgentConnections.open()
                let request = Array("gui apps\n".utf8)
                guard request.withUnsafeBytes({ Relay.writeAll(connection, $0) }) else { throw AgentError.notReady }
                let reader = SocketReader(connection)
                while let line = await reader.line() {
                    guard line.hasPrefix("apps "), let list = try? JSONDecoder().decode([LinuxApp].self, from: Data(line.dropFirst(5).utf8)) else { continue }
                    apps.withLock { $0 = list }
                    await update(to: list)
                }
                close(connection)
            } catch {
                log("lost the machines' apps: \(error)")
            }
        }
    }

    // The launcher of the app whose windows a session shows, for a session started from a shell.
    func launcher(machine: String, appId: String) -> URL? {
        guard let app = apps.withLock({ $0.first { $0.machine == machine && $0.shows(appId: appId) } }) else { return nil }
        return AppLauncher.installed().first { $0.machine == app.machine && $0.id == app.id }.map { URL(filePath: $0.path) }
    }

    private func update(to list: [LinuxApp]) async {
        let folder = Paths.appLaunchers
        var existing: [ExistingLauncher] = []
        var otherNames: Set<String> = []
        for bundle in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            if let launcher = ExistingLauncher(bundle) {
                existing.append(launcher)
            } else {
                otherNames.insert(bundle.deletingPathExtension().lastPathComponent)
            }
        }
        let plan = LauncherPlan(apps: list, existing: existing, otherNames: otherNames, host: Self.hostVersion)
        for bundle in plan.remove {
            do {
                try FileManager.default.removeItem(at: bundle)
                log("removed the launcher \(bundle.lastPathComponent)")
            } catch {
                log("cannot remove \(bundle.path): \(error)")
            }
        }
        for placement in plan.write {
            do {
                try await write(placement)
            } catch {
                log("no launcher for \(placement.app.id) in \(placement.app.machine): \(error)")
            }
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func write(_ placement: LauncherPlan.Placement) async throws {
        let app = placement.app
        let folder = Paths.appLaunchers
        let staging = folder.appending(path: ".new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        let bundle = staging.appending(path: "\(placement.name).app")
        let contents = bundle.appending(path: "Contents")
        // tugd runs with no umask, and a launcher anyone could change would run their code as the user.
        for folder in ["MacOS", "Resources"] {
            try FileManager.default.createDirectory(at: contents.appending(path: folder), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o755])
        }
        guard clonefile(Self.host.appending(path: "Contents/MacOS/tugapp").path, contents.appending(path: "MacOS/tugapp").path, 0) == 0 else {
            throw POSIXError.current
        }
        let icon = try await icon(of: app) ?? Data(contentsOf: Self.host.appending(path: "Contents/Resources/Tug Linux App.icns"))
        try save(icon, to: contents.appending(path: "Resources/AppIcon.icns"))
        let identifier = "dev.tug.app.\(app.machine).\(app.id)".map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "-" }
        var info: [String: Any] = [
            "CFBundleExecutable": "tugapp",
            "CFBundleIdentifier": String(identifier),
            "CFBundleName": placement.name,
            "CFBundleDisplayName": placement.name,
            "CFBundleIconFile": "AppIcon",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "LSMinimumSystemVersion": "26.0",
            "NSHighResolutionCapable": true,
            AppLauncher.machineKey: app.machine,
            AppLauncher.desktopKey: app.id,
            ExistingLauncher.iconKey: app.icon ?? "",
            ExistingLauncher.hostKey: Self.hostVersion,
        ]
        if app.android == true { info[AppLauncher.androidKey] = true }
        if !Paths.isInstalledHome { info["LSEnvironment"] = ["TUG_HOME": Paths.home.path] }
        if let replacing = placement.replacing,
           let x11Scale = NSDictionary(contentsOf: replacing.appending(path: "Contents/Info.plist"))?[AppLauncher.x11ScaleKey] {
            info[AppLauncher.x11ScaleKey] = x11Scale
        }
        try save(try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0), to: contents.appending(path: "Info.plist"))
        // Naming the bundle id keeps macOS's answers for the app, such as notifications, across rewrites.
        try await sign(bundle, as: String(identifier))
        if let replacing = placement.replacing { try? FileManager.default.removeItem(at: replacing) }
        let destination = folder.appending(path: bundle.lastPathComponent)
        try FileManager.default.moveItem(at: bundle, to: destination)
        LSRegisterURL(destination as CFURL, true)
        log("wrote the launcher \(destination.lastPathComponent) for \(app.id) in \(app.machine)")
    }

    private func save(_ data: Data, to file: URL) throws {
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o644]) else { throw POSIXError.current }
    }

    private func icon(of app: LinuxApp) async throws -> Data? {
        guard app.icon != nil else { return nil }
        let reply = try await agent.request("gui icon \(app.machine) \(app.id)")
        guard let space = reply.firstIndex(of: " "), let data = Data(base64Encoded: String(reply[reply.index(after: space)...])),
              let image = NSImage(data: data)
        else { return nil }
        return Self.icns(of: image)
    }

    private static func icns(of image: NSImage) -> Data? {
        let sizes = [16, 32, 64, 128, 256, 512, 1024]
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.icns.identifier as CFString, sizes.count, nil) else { return nil }
        for size in sizes {
            guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let scale = CGFloat(size) / max(image.size.width, image.size.height)
            let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (CGFloat(size) - drawn.width) / 2, y: (CGFloat(size) - drawn.height) / 2, width: drawn.width, height: drawn.height))
            NSGraphicsContext.current = nil
            guard let picture = context.makeImage() else { return nil }
            CGImageDestinationAddImage(destination, picture, nil)
        }
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private func sign(_ bundle: URL, as identifier: String) async throws {
        let codesign = Process()
        codesign.executableURL = URL(filePath: "/usr/bin/codesign")
        codesign.arguments = ["--force", "--sign", "-", "-r=designated => identifier \"\(identifier)\"", bundle.path]
        codesign.standardError = FileHandle.nullDevice
        let status = await withCheckedContinuation { finished in
            codesign.terminationHandler = { finished.resume(returning: $0.terminationStatus) }
            do {
                try codesign.run()
            } catch {
                finished.resume(returning: -1)
            }
        }
        guard status == 0 else { throw SigningError(status: status) }
    }

    private static var host: URL { GuiSessions.hostApp }

    // Launchers are written again when the window host they cloned changes.
    private static var hostVersion: String {
        let modified = (try? FileManager.default.attributesOfItem(atPath: host.appending(path: "Contents/MacOS/tugapp").path))?[.modificationDate] as? Date
        return modified.map { String(Int($0.timeIntervalSince1970)) } ?? ""
    }
}

private struct SigningError: Error, CustomStringConvertible {
    let status: Int32
    var description: String { "codesign exited with \(status)" }
}

// An app as the guest agent reports it (docs/window-protocol.md, Changes).
struct LinuxApp: Codable, Sendable, Equatable {
    var machine: String
    var id: String
    var name: String
    var icon: String?
    var wmClass: String?
    var android: Bool?

    func shows(appId: String) -> Bool {
        [id, wmClass].contains { $0?.caseInsensitiveCompare(appId) == .orderedSame }
    }
}

struct ExistingLauncher: Equatable {
    static let iconKey = "TugIcon"
    static let hostKey = "TugHost"

    var bundle: URL
    var machine: String
    var id: String
    var icon: String
    var host: String

    var name: String { bundle.deletingPathExtension().lastPathComponent }

    init(bundle: URL, machine: String, id: String, icon: String, host: String) {
        self.bundle = bundle
        self.machine = machine
        self.id = id
        self.icon = icon
        self.host = host
    }

    init?(_ bundle: URL) {
        guard bundle.pathExtension == "app", let info = NSDictionary(contentsOf: bundle.appending(path: "Contents/Info.plist")),
              let machine = info[AppLauncher.machineKey] as? String, let id = info[AppLauncher.desktopKey] as? String
        else { return nil }
        self.init(bundle: bundle, machine: machine, id: id, icon: info[Self.iconKey] as? String ?? "", host: info[Self.hostKey] as? String ?? "")
    }
}

// Which launchers to write and which to remove so the folder matches the machines' apps. A launcher keeps its name
// while its app keeps its own, so the Dock and Spotlight never lose it; a new one takes the app's name, or adds the
// machine to it when that name is taken, as it is when two machines have the same app.
struct LauncherPlan: Equatable {
    struct Placement: Equatable {
        var app: LinuxApp
        var name: String
        var replacing: URL?
    }

    var write: [Placement] = []
    var remove: [URL] = []

    init(apps: [LinuxApp], existing: [ExistingLauncher], otherNames: Set<String>, host: String) {
        var current: [String: ExistingLauncher] = [:]
        for launcher in existing {
            if current["\(launcher.machine)/\(launcher.id)"] == nil, apps.contains(where: { $0.machine == launcher.machine && $0.id == launcher.id }) {
                current["\(launcher.machine)/\(launcher.id)"] = launcher
            } else {
                remove.append(launcher.bundle)
            }
        }
        let sorted = apps.sorted { ($0.machine, $0.id) < ($1.machine, $1.id) }
        var taken = Set(otherNames.map { $0.lowercased() })
        var kept: [String: String] = [:]
        for app in sorted {
            if let launcher = current["\(app.machine)/\(app.id)"], Self.names(for: app).contains(launcher.name) {
                kept["\(app.machine)/\(app.id)"] = launcher.name
                taken.insert(launcher.name.lowercased())
            }
        }
        for app in sorted {
            let key = "\(app.machine)/\(app.id)"
            let launcher = current[key]
            guard let name = kept[key] ?? Self.names(for: app).first(where: { !taken.contains($0.lowercased()) }) else { continue }
            taken.insert(name.lowercased())
            if let launcher, launcher.name == name, launcher.icon == app.icon ?? "", launcher.host == host { continue }
            write.append(Placement(app: app, name: name, replacing: launcher?.bundle))
        }
    }

    static func names(for app: LinuxApp) -> [String] {
        let cleaned = app.name.map { $0 == "/" || $0 == ":" ? "-" : $0 }
        var name = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = app.id }
        return [name, "\(name) (\(app.machine))", "\(name) (\(app.machine), \(app.id))"]
    }
}
