import Foundation
import TugCore

let usage = """
    usage: tug install | uninstall | start | stop
           tug status [--json]
           tug doctor [--json]
           tug clock <container> <time|reset>
           tug clock --project <compose project> <time|reset>
           tug clock --machine <machine> <time|reset>
           \(VirtualMachines.usage)
           \(Machines.usage)
           \(Apps.usage)
           \(Android.usage)

    <time> is the same as the tug.clock label: -30d, +2h, +90m, +45s,
    2026-01-01T09:00:00 (UTC) or 2026-01-01T09:00:00+05:30. Any running container
    can be moved; reset puts it back on its tug.clock label, or on the Mac's clock.

    tug app run opens a Linux GUI program's windows as Mac windows; run prints the session, which
    tug app stop takes. --clock is for --image only. In app windows Cmd works as Ctrl, unless
    "appKeys": "linux" is in ~/.tug/config.json, which makes it Super.

    A machine is a Linux distro with systemd that keeps its packages, runs in Tug's VM, has /Users
    at the same path, and puts the ports it listens on at localhost on the Mac. Images: ubuntu,
    debian, fedora, alpine, archlinux (amd64 only).

    tug android runs Android 13 in Tug's VM, each named instance with its own data and adb port on
    the Mac's localhost; the name defaults to android. Its app windows open as Mac windows.

    status never starts the VM. doctor checks the Mac, the install and the engine,
    and starts the VM to ping Docker if it is stopped.

    Exit codes: 0 done, 1 failed, 2 wrong usage, 3 Tug not installed or not running.
    """

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch (arguments.first, arguments.count) {
    case ("install", 1): try Installation.install()
    case ("uninstall", 1): try Installation.uninstall()
    case ("start", 1): try await Lifecycle.start()
    case ("stop", 1): try await Lifecycle.stop()
    case ("status", 1): try await StatusReport.show()
    case ("status", 2) where arguments[1] == "--json": try await StatusReport.showJSON()
    case ("doctor", 1): try await Doctor.run(json: false)
    case ("doctor", 2) where arguments[1] == "--json": try await Doctor.run(json: true)
    case ("clock", 3): try await ClockChange.run(container: arguments[1], time: arguments[2])
    case ("clock", 4) where arguments[1] == "--project": try await ClockChange.run(project: arguments[2], time: arguments[3])
    case ("clock", 4) where arguments[1] == "--machine": try await ClockChange.run(machine: arguments[2], time: arguments[3])
    case ("help", 1), ("-h", 1), ("--help", 1): print(usage)
    case ("vm", _) where try await VirtualMachines.run(Array(arguments.dropFirst())): break
    case ("machine", _) where try await Machines.run(Array(arguments.dropFirst())): break
    case ("app", _) where try await Apps.run(Array(arguments.dropFirst())): break
    case ("android", _) where try await Android.run(Array(arguments.dropFirst())): break
    default:
        FileHandle.standardError.write(Data("tug: wrong usage \"\(arguments.joined(separator: " "))\", run tug help for the commands\n".utf8))
        exit(ExitCode.wrongUsage)
    }
} catch let failure as Failure {
    FileHandle.standardError.write(Data("tug: \(failure)\n".utf8))
    exit(failure.exitCode)
} catch ControlError.notRunning {
    FileHandle.standardError.write(Data("tug: \(Failure.notRunning)\n".utf8))
    exit(ExitCode.unreachable)
} catch {
    FileHandle.standardError.write(Data("tug: \(error)\n".utf8))
    exit(ExitCode.failed)
}
