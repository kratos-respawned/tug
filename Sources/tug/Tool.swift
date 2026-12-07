import Foundation

enum Tool {
    static func run(_ tool: String, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        // A DOCKER_CONTEXT=tug in the caller's shell would make docker treat tug as the current context.
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "DOCKER_CONTEXT" && $0.key != "DOCKER_HOST" }
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }
}
