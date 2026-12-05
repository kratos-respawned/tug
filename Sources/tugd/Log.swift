import Foundation

func log(_ message: String) {
    let time = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
    FileHandle.standardError.write(Data("\(time) \(message)\n".utf8))
}
