import AppKit
import TugCore

// A shell in whatever app opens .command files (Terminal unless the user picked another).
enum Terminal {
    // Through the docker command on Tug's own socket, so the user's docker context does not matter.
    static func openShell(in container: Container) throws {
        let socket = quoted("unix://" + Paths.dockerSocket.path)
        try open(named: container.shortID, title: container.name, running: """
            if ! command -v docker >/dev/null; then
              echo "Tug opens shells with the docker command, which is not installed on this Mac."
              exit 1
            fi
            exec docker -H \(socket) exec -it \(container.id) sh -c 'command -v bash >/dev/null && exec bash || exec sh'
            """)
    }

    // A development engine has a home of its own, which the shell must be told about.
    static func openShell(in machine: Machine) throws {
        guard let tug = InstalledTug.command else { throw TerminalError.noTugCommand }
        let home = Paths.isInstalledHome ? "" : "export TUG_HOME=\(quoted(Paths.home.path))\n"
        try open(named: "machine-\(machine.name)", title: machine.name, running: home + "exec \(quoted(tug.path)) machine shell \(quoted(machine.name))")
    }

    private static func open(named name: String, title: String, running command: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Tug", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "\(name).command")
        let text = """
            #!/bin/zsh -l
            clear
            printf '\\033]0;%s\\007' \(quoted(title))
            \(command)

            """
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacing("'", with: "'\\''") + "'"
    }
}

enum TerminalError: LocalizedError {
    case noTugCommand

    var errorDescription: String? { "the tug command is not installed; run tug install" }
}
