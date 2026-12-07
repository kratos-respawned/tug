import Foundation
import TugCore

// A client that hangs up mid reply must not end the daemon.
signal(SIGPIPE, SIG_IGN)

// launchd allows 256 open files, and libkrun keeps every closed guest connection open for 5 s.
var files = rlimit()
var perProcess: Int32 = 0
var size = MemoryLayout<Int32>.size
sysctlbyname("kern.maxfilesperproc", &perProcess, &size, nil, 0)
getrlimit(RLIMIT_NOFILE, &files)
files.rlim_cur = min(files.rlim_max, rlim_t(perProcess))
setrlimit(RLIMIT_NOFILE, &files)

try? FileManager.default.createDirectory(at: Paths.home, withIntermediateDirectories: true)
let lock = open(Paths.daemonLock.path, O_RDWR | O_CREAT, 0o644)
guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
    let owner = (try? String(contentsOf: Paths.daemonLock, encoding: .utf8)) ?? "unknown"
    log("another tugd is already running (pid \(owner)), exiting")
    DockerSocket.fromLaunchd()?.refuseClients(saying: "another tugd is already running (pid \(owner)) outside launchd; stop it first")
    exit(1)
}
ftruncate(lock, 0)
_ = "\(getpid())".withCString { write(lock, $0, strlen($0)) }

let daemon: Daemon
do {
    daemon = Daemon(settings: try Settings.load())
} catch {
    log("cannot read \(Paths.settings.path): \(error)")
    DockerSocket.fromLaunchd()?.refuseClients(saying: "Tug cannot read \(Paths.settings.path): \(error)")
    exit(1)
}

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
termination.setEventHandler { @Sendable [daemon] in Task { await daemon.shutDown() } }
termination.resume()

Task {
    do {
        try await daemon.run()
    } catch {
        log("cannot start: \(error)")
        exit(1)
    }
}
dispatchMain()
