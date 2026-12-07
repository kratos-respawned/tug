import CryptoKit
import Foundation
import Synchronization

public enum VMInstaller: Sendable, Equatable {
    case file(URL)
    case download(URL)

    // A web address is downloaded, anything else is a path on the Mac.
    public init(_ text: String) {
        if let url = URL(string: text), ["http", "https"].contains(url.scheme), url.host() != nil {
            self = .download(url)
        } else {
            self = .file(URL(filePath: (text as NSString).expandingTildeInPath).standardizedFileURL)
        }
    }
}

public struct VMRecipe: Sendable, Equatable {
    public var name: String
    public var installer: VMInstaller
    public var sha256: String?
    public var cpus: Int
    public var memoryMiB: Int
    public var diskBytes: UInt64

    public init(name: String, installer: VMInstaller, sha256: String? = nil, cpus: Int, memoryMiB: Int, diskBytes: UInt64) {
        self.name = name
        self.installer = installer
        self.sha256 = sha256
        self.cpus = cpus
        self.memoryMiB = memoryMiB
        self.diskBytes = diskBytes
    }

    public func problem(takenNames: Set<String>, limits: VMLimits) -> String? {
        if !VMStore.isValid(name) { return "a VM name is letters, digits, dots, dashes and underscores" }
        if takenNames.contains(name) { return "a VM named \(name) already exists" }
        if let problem = limits.problem(cpus: cpus, memoryMiB: memoryMiB) { return problem }
        if diskBytes < VMLimits.smallestDiskBytes { return "the disk must be at least \(VMLimits.smallestDiskBytes >> 30)G" }
        if let sha256, sha256.range(of: "^[0-9A-Fa-f]{64}$", options: .regularExpression) == nil {
            return "a SHA-256 is 64 hexadecimal digits"
        }
        return nil
    }
}

public enum VMCreationStep: Sendable, Equatable {
    case downloading(done: Int64, total: Int64?)
    case checking
}

extension VMStore {
    // A VM that fails or is cancelled while its installer downloads or is checked leaves nothing behind.
    public static func create(_ recipe: VMRecipe, limits: VMLimits = .mac,
                              progress: @escaping @Sendable (VMCreationStep) -> Void = { _ in }) async throws -> DesktopVM {
        let taken = Set(all().map(\.name))
        if let problem = recipe.problem(takenNames: taken, limits: limits) { throw VMError.refused(problem) }
        let vm = newVM(named: recipe.name)
        let installer: URL = switch recipe.installer {
        case .file(let file): file
        case .download: vm.downloadedInstaller
        }
        if case .file = recipe.installer, !FileManager.default.fileExists(atPath: installer.path) {
            throw VMError.refused("no file at \(installer.path)")
        }
        let settings = VMSettings(cpus: recipe.cpus, memoryMiB: recipe.memoryMiB, installer: installer.path, macAddress: randomMACAddress())
        try vm.create(settings, diskBytes: recipe.diskBytes)
        do {
            if case .download(let url) = recipe.installer {
                try await Download.fetch(url, to: installer) { progress(.downloading(done: $0, total: $1)) }
            }
            if let sha256 = recipe.sha256 {
                progress(.checking)
                try check(installer, sha256: sha256)
            }
        } catch {
            try? FileManager.default.removeItem(at: vm.folder)
            throw error
        }
        return vm
    }

    private static func check(_ file: URL, sha256 expected: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else { throw VMError.refused("\(file.lastPathComponent) has SHA-256 \(actual), not \(expected)") }
    }
}

extension DesktopVM {
    // Each VM runs in its own Tug VM process, which outlives whoever started it.
    public func launch(helper app: URL, headless: Bool) throws {
        guard FileManager.default.fileExists(atPath: app.path) else { throw VMError.refused("no Tug VM.app at \(app.path)") }
        try? FileManager.default.removeItem(at: helperLog)
        let launch = Process()
        launch.executableURL = URL(filePath: "/usr/bin/open")
        launch.arguments = ["-n", app.path, "--env", "TUG_HOME=\(Paths.home.path)", "--stderr", helperLog.path, "--args", name]
            + (headless ? ["--headless"] : [])
        try launch.run()
        launch.waitUntilExit()
        guard launch.terminationStatus == 0 else { throw VMError.refused("macOS could not open \(app.path)") }
    }

    // The helper's first answer once it is up, or what it logged if it ended without answering.
    public func firstAnswer(within limit: Duration = .seconds(120)) async throws -> VMReply {
        let started = ContinuousClock.now
        while started.duration(to: .now) < limit {
            if let reply = try? ask(.info) { return reply }
            if !isRunning, started.duration(to: .now) > .seconds(2) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw VMError.refused(helperMessages.last ?? "\(name) did not start, see \(helperLog.path)")
    }

    public var helperMessages: [String] {
        let log = (try? String(contentsOf: helperLog, encoding: .utf8)) ?? ""
        return log.split(separator: "\n").filter { $0.hasPrefix("tugvm: ") }.map { String($0.dropFirst("tugvm: ".count)) }
    }
}

private final class Download: NSObject, URLSessionDownloadDelegate, Sendable {
    private struct State {
        var finished: CheckedContinuation<Void, any Error>?
        var reported = ContinuousClock.now
    }

    private let destination: URL
    private let progress: @Sendable (Int64, Int64?) -> Void
    private let state = Mutex(State())

    private init(destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    static func fetch(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        let download = Download(destination: destination, progress: progress)
        let session = URLSession(configuration: .default, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    download.state.withLock { $0.finished = continuation }
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw VMError.refused("\(url.absoluteString): \(error.localizedDescription)")
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData written: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let isDue = state.withLock { state in
            guard state.reported.duration(to: .now) > .milliseconds(200) else { return false }
            state.reported = .now
            return true
        }
        if isDue { progress(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil) }
    }

    // The file is gone once this returns, so it moves into place here.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            return finish(VMError.refused("\(downloadTask.originalRequest?.url?.absoluteString ?? "the server") answered \(status)"))
        }
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            finish(nil)
        } catch {
            finish(error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error { finish(error) }
    }

    private func finish(_ error: (any Error)?) {
        guard let finished = state.withLock({ state in defer { state.finished = nil }; return state.finished }) else { return }
        if let error { finished.resume(throwing: error) } else { finished.resume() }
    }
}
