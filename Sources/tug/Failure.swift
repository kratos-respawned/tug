enum ExitCode {
    static let failed: Int32 = 1
    static let wrongUsage: Int32 = 2
    static let unreachable: Int32 = 3
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    let exitCode: Int32

    init(_ description: String, exitCode: Int32 = ExitCode.failed) {
        self.description = description
        self.exitCode = exitCode
    }

    static let notRunning = Failure("Tug is not running, start it with tug start", exitCode: ExitCode.unreachable)
}
