import Foundation

public struct VMSettings: Codable, Sendable, Equatable {
    public var cpus: Int
    public var memoryMiB: Int
    public var installer: String?
    public var macAddress: String
    public var sharp = true

    public init(cpus: Int, memoryMiB: Int, installer: String?, macAddress: String) {
        self.cpus = cpus
        self.memoryMiB = memoryMiB
        self.installer = installer
        self.macAddress = macAddress
    }
}

public enum VMState: String, Codable, Sendable {
    case running, suspended, stopped
}

public struct DesktopVM: Sendable {
    public let name: String
    public let folder: URL

    public init(name: String, folder: URL) {
        self.name = name
        self.folder = folder
    }

    public var settingsFile: URL { folder.appending(path: "config.json") }
    public var disk: URL { folder.appending(path: "disk.img") }
    public var downloadedInstaller: URL { folder.appending(path: "installer.iso") }
    public var efiVariables: URL { folder.appending(path: "efi-vars") }
    public var machineIdentifier: URL { folder.appending(path: "machine-id") }
    public var savedState: URL { folder.appending(path: "state.vzsave") }
    public var controlSocket: URL { folder.appending(path: "control.sock") }
    // Holds the helper's pid under a lock while it runs, and is emptied when it ends cleanly.
    public var helperLock: URL { folder.appending(path: "tugvm.pid") }
    public var helperLog: URL { folder.appending(path: "tugvm.log") }

    public func settings() throws -> VMSettings {
        try JSONDecoder().decode(VMSettings.self, from: Data(contentsOf: settingsFile))
    }

    public func save(_ settings: VMSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: settingsFile, options: .atomic)
    }

    public var state: VMState {
        if isRunning { return .running }
        return FileManager.default.fileExists(atPath: savedState.path) ? .suspended : .stopped
    }

    public var isRunning: Bool {
        let descriptor = open(helperLock.path, O_RDONLY)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return flock(descriptor, LOCK_SH | LOCK_NB) != 0
    }

    public var wasNotShutDown: Bool {
        guard !isRunning, let pid = try? String(contentsOf: helperLock, encoding: .utf8) else { return false }
        return !pid.isEmpty
    }

    // Once the disk has a partition table the installer has run, so the VM boots from the disk alone.
    public var needsInstaller: Bool {
        guard let handle = try? FileHandle(forReadingFrom: disk) else { return true }
        defer { try? handle.close() }
        try? handle.seek(toOffset: 512)
        return (try? handle.read(upToCount: 8)) != Data("EFI PART".utf8)
    }

    // The disk is sparse: it takes space on the Mac only as the guest writes to it.
    public func create(_ settings: VMSettings, diskBytes: UInt64) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try save(settings)
        FileManager.default.createFile(atPath: disk.path, contents: nil)
        let handle = try FileHandle(forWritingTo: disk)
        defer { try? handle.close() }
        try handle.truncate(atOffset: diskBytes)
    }

    public func ask(_ request: VMRequest, waitingUpTo timeout: Duration = .seconds(5)) throws -> VMReply {
        guard let connection = try? UnixSocket.connect(to: controlSocket.path) else { throw VMError.notRunning(name) }
        defer { close(connection) }
        var noSignal: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var limit = timeval(tv_sec: Int(timeout.components.seconds), tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let line = try JSONEncoder().encode(request) + Data("\n".utf8)
        guard line.withUnsafeBytes({ write(connection, $0.baseAddress, $0.count) }) == line.count else { throw VMError.notRunning(name) }
        var reply = Data()
        var byte: UInt8 = 0
        while read(connection, &byte, 1) == 1, byte != UInt8(ascii: "\n") { reply.append(byte) }
        guard let decoded = try? JSONDecoder().decode(VMReply.self, from: reply) else { throw VMError.noAnswer(name) }
        if let error = decoded.error { throw VMError.refused(error) }
        return decoded
    }
}

public enum VMRequest: Codable, Sendable, Equatable {
    case info, show, suspend
    case stop(force: Bool)
}

public struct VMReply: Codable, Sendable, Equatable {
    public var error: String?
    public var pid: Int32?
    public var display: String?
    public var resumed: Bool?
    // The version of tug-guest while it is connected.
    public var guestTools: String?

    public init(error: String? = nil, pid: Int32? = nil, display: String? = nil, resumed: Bool? = nil, guestTools: String? = nil) {
        self.error = error
        self.pid = pid
        self.display = display
        self.resumed = resumed
        self.guestTools = guestTools
    }
}

public enum VMError: Error, Equatable, CustomStringConvertible {
    case notFound(String)
    case notRunning(String)
    case noAnswer(String)
    case refused(String)

    public var description: String {
        switch self {
        case .notFound(let name): "no VM named \(name), see tug vm list"
        case .notRunning(let name): "\(name) is not running"
        case .noAnswer(let name): "\(name) did not answer"
        case .refused(let reason): reason
        }
    }
}

public enum VMStore {
    public static let folder = Paths.home.appending(path: "vms")

    public static func vm(named name: String) throws -> DesktopVM {
        let vm = DesktopVM(name: name, folder: folder.appending(path: name))
        guard isValid(name), FileManager.default.fileExists(atPath: vm.settingsFile.path) else { throw VMError.notFound(name) }
        return vm
    }

    public static func all() -> [DesktopVM] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().compactMap { try? vm(named: $0) }
    }

    public static func isValid(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,62}$"#, options: .regularExpression) != nil
    }

    public static func newVM(named name: String) -> DesktopVM {
        DesktopVM(name: name, folder: folder.appending(path: name))
    }

    public static func delete(_ vm: DesktopVM) throws {
        guard !vm.isRunning else { throw VMError.refused("\(vm.name) is running, stop it first") }
        try FileManager.default.removeItem(at: vm.folder)
    }

    public static func randomMACAddress() -> String {
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = bytes[0] & 0xfc | 0x02
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }
}
