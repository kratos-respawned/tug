import Foundation
import TugWire

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("fixtures", 2):
    try Fixtures.write(to: URL(filePath: arguments[1]))
case ("play", 2...):
    var options = FakeSession.Options()
    for option in arguments.dropFirst(2) {
        let words = option.split(separator: "=").map(String.init)
        switch words[0] {
        case "--stay": options.stay = true
        case "--animate":
            options.animate = true
            let size = words.count == 2 ? words[1].split(separator: "x").compactMap { Int($0) } : []
            if size.count == 2 { options.animatedSize = Size(width: size[0], height: size[1]) }
        default:
            FileHandle.standardError.write(Data("fake-guest: unknown option \(option)\n".utf8))
            exit(2)
        }
    }
    try FakeSession(socketPath: arguments[1], options: options).run()
default:
    FileHandle.standardError.write(Data("usage: fake-guest fixtures <folder> | play <socket> [--stay] [--animate[=1200x800]]\n".utf8))
    exit(2)
}
