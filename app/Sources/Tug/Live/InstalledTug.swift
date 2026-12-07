import Foundation
import TugCore

// tug install points launchd at tugd; the tug command and Tug VM.app sit beside it.
enum InstalledTug {
    static var command: URL? {
        guard let tug = folder?.appending(path: "tug"), FileManager.default.isExecutableFile(atPath: tug.path) else { return nil }
        return tug
    }

    static var vmApp: URL? {
        guard let app = folder?.appending(path: "../Tug VM.app").standardizedFileURL, FileManager.default.fileExists(atPath: app.path) else { return nil }
        return app
    }

    private static var folder: URL? {
        guard let agent = NSDictionary(contentsOf: Paths.launchAgent),
              let daemon = (agent["ProgramArguments"] as? [String])?.first else { return nil }
        return URL(filePath: daemon).deletingLastPathComponent()
    }
}
