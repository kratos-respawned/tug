import AppKit
import TugCore

// A shell in a container, in whatever app opens .command files (Terminal unless the user picked another),
// through the docker command on Tug's own socket so the user's docker context does not matter.
enum Terminal {
    static func openShell(in container: Container) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Tug", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "\(container.shortID).command")
        let socket = quoted("unix://" + Paths.dockerSocket.path)
        let text = """
            #!/bin/zsh -l
            clear
            printf '\\033]0;%s\\007' \(quoted(container.name))
            if ! command -v docker >/dev/null; then
              echo "Tug opens shells with the docker command, which is not installed on this Mac."
              exit 1
            fi
            exec docker -H \(socket) exec -it \(container.id) sh -c 'command -v bash >/dev/null && exec bash || exec sh'

            """
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        NSWorkspace.shared.open(script)
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacing("'", with: "'\\''") + "'"
    }
}
