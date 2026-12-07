import Foundation

switch CommandLine.arguments.dropFirst().first {
case "fixtures" where CommandLine.arguments.count == 3:
    try Fixtures.write(to: URL(filePath: CommandLine.arguments[2]))
default:
    FileHandle.standardError.write(Data("usage: fake-guest fixtures <folder>\n".utf8))
    exit(2)
}
