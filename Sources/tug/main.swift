import Foundation
import TugCore

let usage = """
    usage: tug install | uninstall | start | stop | status
           tug clock <container> <time|reset>
           tug clock --project <compose project> <time|reset>
           \(VirtualMachines.usage)

    <time> is the same as the tug.clock label: -30d, +2h, +90m, +45s,
    2026-01-01T09:00:00 (UTC) or 2026-01-01T09:00:00+05:30. Any running container
    can be moved; reset puts it back on its tug.clock label, or on the Mac's clock.
    """

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch (arguments.first, arguments.count) {
    case ("install", 1): try Installation.install()
    case ("uninstall", 1): try Installation.uninstall()
    case ("start", 1): try await Lifecycle.start()
    case ("stop", 1): try await Lifecycle.stop()
    case ("status", 1): try await StatusReport.show()
    case ("clock", 3): try await ClockChange.run(container: arguments[1], time: arguments[2])
    case ("clock", 4) where arguments[1] == "--project": try await ClockChange.run(project: arguments[2], time: arguments[3])
    case ("vm", _) where try await VirtualMachines.run(Array(arguments.dropFirst())): break
    default:
        print(usage)
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("tug: \(error)\n".utf8))
    exit(1)
}
