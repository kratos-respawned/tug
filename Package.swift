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
        .executableTarget(name: "tugvm", dependencies: ["TugCore"]),
        .target(name: "TugWire"),
        .executableTarget(name: "tugapp", dependencies: ["TugCore", "TugWire"]),
        .executableTarget(name: "fake-guest", dependencies: ["TugCore", "TugWire"], path: "Tests/FakeGuest"),
        .testTarget(
            name: "tugdTests",
            dependencies: ["tugd"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", libkrun])]
        ),
        .testTarget(name: "TugCoreTests", dependencies: ["TugCore"]),
        .testTarget(name: "tugvmTests", dependencies: ["tugvm"], exclude: ["run.sh"]),
        .testTarget(name: "tugappTests", dependencies: ["tugapp", "fake-guest", "TugCore", "TugWire"], resources: [.copy("Fixtures")]),
    ]
)
