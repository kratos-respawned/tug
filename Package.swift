// swift-tools-version: 6.0
import PackageDescription

let libkrun = Context.packageDirectory + "/build/libkrun-out/lib"

let package = Package(
    name: "tug",
    platforms: [.macOS("26.0")],
    products: [.library(name: "TugCore", targets: ["TugCore"])],
    targets: [
        .target(name: "TugCore"),
        .systemLibrary(name: "CKrun", path: "Sources/CKrun"),
        .executableTarget(
            name: "tugd",
            dependencies: ["TugCore", "CKrun"],
            linkerSettings: [.unsafeFlags(["-L\(libkrun)", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../lib"])]
        ),
        .executableTarget(name: "tug", dependencies: ["TugCore"]),
        .testTarget(
            name: "tugdTests",
            dependencies: ["tugd"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", libkrun])]
        ),
        .testTarget(name: "TugCoreTests", dependencies: ["TugCore"]),
    ]
)
